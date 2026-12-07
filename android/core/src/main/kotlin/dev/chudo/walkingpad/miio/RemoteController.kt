package dev.chudo.walkingpad.miio

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * The remote's logic (port of the Swift `WalkingPadRemoteViewModel`). Not thread-safe on purpose:
 * call it from one thread only, the one `scope` runs on (the Android main thread in the app).
 * `revision` changes on every state change so a UI knows when to redraw.
 */
class RemoteController(
    configuration: WalkingPadMiioClient.Config?,
    speedCap: WalkingPadSpeed = DEFAULT_SPEED_CAP,
    private val scope: CoroutineScope,
    private val timing: Timing = Timing(),
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
    private val clientFactory: (WalkingPadMiioClient.Config) -> WalkingPadMiioClient = { WalkingPadMiioClient(it) },
) {
    data class Timing(
        val pollIntervalMs: Long = 1_000,
        val speedSpacingMs: Long = 700,
        val stopResendMs: Long = 250,
        val stopDeadlineOverrideMs: Long? = null,
    )

    sealed interface Connection {
        data object NotConfigured : Connection
        data object Idle : Connection
        data object Connecting : Connection
        data object Connected : Connection
        data class Failed(val reason: String) : Connection
    }

    companion object {
        val MIN_WALKING_SPEED: WalkingPadSpeed = WalkingPadSpeed.of(2)!!
        val DEFAULT_SPEED_CAP: WalkingPadSpeed = WalkingPadSpeed.of(8)!!
    }

    private val _revision = MutableStateFlow(0)
    val revision: StateFlow<Int> = _revision.asStateFlow()

    var configuration: WalkingPadMiioClient.Config? = configuration
        private set
    var speedCap: WalkingPadSpeed = speedCap
        private set
    var connection: Connection = if (configuration == null) Connection.NotConfigured else Connection.Idle
        private set
    var lastStopOutcome: StopOutcome? = null
        private set
    var message: String? = null
        private set
    var speedTarget: WalkingPadSpeed? = null
        private set

    private val safety = RemoteSafety()
    val status: WalkingPadStatus? get() = safety.latest

    private var client: WalkingPadMiioClient? = null
    private var pollJob: Job? = null
    private var startJob: Job? = null
    private var speedJob: Job? = null
    private var stopJob: Job? = null
    private var stopGeneration = 0
    private var lastSpeedSentAt: Long? = null

    // Derived state for the UI

    fun now(): Long = clock()
    fun belt(now: Long = clock()): BeltState = safety.state(now)
    fun isFresh(now: Long = clock()): Boolean = safety.isFresh(now)
    fun canStart(now: Long = clock()): Boolean = client != null && safety.canStart(now)
    val speedRange: ClosedRange<WalkingPadSpeed> get() = MIN_WALKING_SPEED..maxOf(MIN_WALKING_SPEED, speedCap)

    fun canChangeSpeed(delta: Int, now: Long = clock()): Boolean {
        if (!safety.canChangeSpeed(now)) return false
        val base = speedBase(now) ?: return false
        return base.stepped(delta, speedRange) != null
    }

    // Lifecycle

    fun configure(configuration: WalkingPadMiioClient.Config, speedCap: WalkingPadSpeed) {
        deactivate()
        this.configuration = configuration
        this.speedCap = speedCap
        connection = Connection.Idle
        activate()
    }

    fun activate() {
        val config = configuration ?: return
        if (pollJob?.isActive == true) return
        val c = clientFactory(config)
        client = c
        connection = Connection.Connecting
        message = null
        changed()
        pollJob = scope.launch {
            try {
                c.handshake()
                connection = Connection.Connected
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                connection = Connection.Failed(e.message ?: e.toString())
            }
            changed()
            while (isActive) {
                pollOnce(c)
                delay(timing.pollIntervalMs)
            }
        }
    }

    fun deactivate() {
        listOf(pollJob, startJob, speedJob, stopJob).forEach { it?.cancel() }
        pollJob = null; startJob = null; speedJob = null; stopJob = null
        speedTarget = null
        if (safety.state(clock()) == BeltState.Stopping) lastStopOutcome = StopOutcome.NotConfirmed
        safety.reset()
        client?.close()
        client = null
        if (configuration != null) connection = Connection.Idle
        changed()
    }

    // Intents

    fun start() {
        val now = clock()
        val c = client ?: return
        if (!safety.canStart(now)) return
        safety.startSent(now)
        lastStopOutcome = null
        message = null
        changed()
        val generation = stopGeneration
        startJob = scope.launch {
            try {
                val power = c.send(MiioRequest.Property(ReadableProperty.Power))
                if (stopGeneration != generation) return@launch
                if (power.firstString != "on") require(c.send(MiioRequest.PowerOn), "power on")
                if (stopGeneration != generation) return@launch
                if (safety.latest?.mode != 1) require(c.send(MiioRequest.ManualMode), "manual mode")
                if (stopGeneration != generation) return@launch
                require(c.send(MiioRequest.Run), "START")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (stopGeneration != generation) return@launch
                safety.startFailed()
                message = "START failed: ${e.message}"
                changed()
            }
        }
    }

    /** STOP: cancels everything else, goes on the wire at once, then confirms or says it could not. */
    fun stop() {
        stopGeneration++
        startJob?.cancel(); speedJob?.cancel()
        startJob = null; speedJob = null
        speedTarget = null
        val now = clock()
        val c = client
        if (c == null) {
            lastStopOutcome = StopOutcome.NotSent("Not connected. STOP cannot be sent. Use the treadmill's power switch.")
            changed()
            return
        }
        val speedAtStop = safety.latest?.speedKmh
        safety.stopRequested(now)
        lastStopOutcome = null
        message = null
        c.sendStopImmediately()
        stopJob?.cancel()
        val deadline = now + (timing.stopDeadlineOverrideMs ?: RemoteSafety.stopDeadlineMs(speedAtStop))
        stopJob = scope.launch { confirmStop(c, deadline) }
        changed()
    }

    fun speedUp() = requestSpeedChange(+1)
    fun speedDown() = requestSpeedChange(-1)

    // Internals

    private fun changed() {
        _revision.value = _revision.value + 1
    }

    private fun require(reply: MiioReply, what: String) {
        if (!reply.isAcknowledged) {
            val why = reply.error?.let { "${it.message} (${it.code})" } ?: "no acknowledgement"
            throw IllegalStateException("the treadmill refused $what: $why")
        }
    }

    private suspend inline fun <T> orNull(block: () -> T): T? = try {
        block()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        null
    }

    private suspend fun pollOnce(c: WalkingPadMiioClient) {
        if (safety.state(clock()) == BeltState.Stopping) return // the STOP loop polls on its own
        try {
            val reply = c.send(MiioRequest.StatusAll)
            if (client !== c) return
            WalkingPadStatus.fromAllResult(reply.result)?.let {
                ingest(it)
                connection = Connection.Connected
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: MiioClientException.NotConnected) {
            // closed on purpose
        } catch (e: Exception) {
            connection = Connection.Failed(e.message ?: e.toString())
        }
        changed()
    }

    private fun ingest(status: WalkingPadStatus) {
        safety.ingest(status, clock())?.let { outcome ->
            lastStopOutcome = outcome
            stopJob?.cancel()
            stopJob = null
        }
    }

    private suspend fun confirmStop(c: WalkingPadMiioClient, deadline: Long) {
        while (clock() < deadline) {
            if (orNull { c.send(MiioRequest.Stop) }?.isAcknowledged == true) safety.stopAcknowledged()
            val status = orNull { c.send(MiioRequest.StatusAll) }?.let { WalkingPadStatus.fromAllResult(it.result) }
            if (status != null) {
                val outcome = safety.ingest(status, clock())
                changed()
                if (outcome != null) {
                    lastStopOutcome = outcome
                    changed()
                    return
                }
            }
            delay(timing.stopResendMs)
        }
        currentCoroutineContext().ensureActive()
        safety.stopDeadlinePassed()
        lastStopOutcome = StopOutcome.NotConfirmed
        changed()
    }

    private fun speedBase(now: Long): WalkingPadSpeed? {
        speedTarget?.let { return it }
        val running = safety.state(now) as? BeltState.Running ?: return null
        return WalkingPadSpeed.ofKmh(Math.round(running.speedKmh * 2) / 2.0)
    }

    private fun requestSpeedChange(delta: Int) {
        val now = clock()
        if (!safety.canChangeSpeed(now)) return
        val base = speedBase(now) ?: return
        val target = base.stepped(delta, speedRange)
        if (target == null) {
            message = if (delta > 0) "Speed cap is $speedCap. Change it in Settings." else "Lowest speed is $MIN_WALKING_SPEED. Use STOP to stop."
            changed()
            return
        }
        speedTarget = target
        message = null
        changed()
        val c = client ?: return
        if (speedJob?.isActive == true) return
        val generation = stopGeneration
        speedJob = scope.launch { sendSpeedTargets(c, generation) }
    }

    private suspend fun sendSpeedTargets(c: WalkingPadMiioClient, generation: Int) {
        while (true) {
            val target = speedTarget ?: return
            if (stopGeneration != generation) return
            lastSpeedSentAt?.let { last ->
                val wait = timing.speedSpacingMs - (clock() - last)
                if (wait > 0) delay(wait)
            }
            if (stopGeneration != generation || !safety.canChangeSpeed(clock())) {
                speedTarget = null
                changed()
                return
            }
            val reply = orNull { c.send(MiioRequest.Speed(target)) }
            lastSpeedSentAt = clock()
            if (speedTarget == target) speedTarget = null
            if (reply?.isAcknowledged != true) message = "Speed change to $target was not acknowledged."
            changed()
        }
    }
}
