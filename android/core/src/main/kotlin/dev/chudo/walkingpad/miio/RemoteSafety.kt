package dev.chudo.walkingpad.miio

/** What the remote is willing to say about the belt. */
sealed interface BeltState {
    /** No fresh status: never received, stale, or just (re)connected. */
    data object Unknown : BeltState
    data object Idle : BeltState
    /** START accepted; waiting for the belt to move (the treadmill counts down ~4 s). */
    data object Starting : BeltState
    data class Running(val speedKmh: Double) : BeltState
    /** STOP requested; waiting for an acknowledged STOP and a fresh speed of 0. */
    data object Stopping : BeltState
    /** The STOP deadline passed without confirmation. Only a fresh speed 0 clears it. */
    data object StopNotConfirmed : BeltState
}

sealed interface StopOutcome {
    data class Confirmed(val afterMs: Long) : StopOutcome
    data object NotConfirmed : StopOutcome
    data class NotSent(val reason: String) : StopOutcome
}

/**
 * Pure state machine, no I/O and no clock of its own (callers pass `now` in milliseconds from a
 * monotonic clock). Port of the Swift `WalkingPadRemoteSafety`:
 *
 * 1. Never START after connect: START only from Idle, which needs fresh telemetry.
 * 2. No auto-resume: nothing here schedules a command.
 * 3. STOP is always accepted and pre-empts START and speed changes.
 * 4. STOP is confirmed (acknowledged + fresh speed 0) or reported as not confirmed.
 * 5. Silence never means stopped: stale telemetry is Unknown.
 * 6. Speed changes only while Running with fresh telemetry.
 */
class RemoteSafety {
    companion object {
        const val STALE_AFTER_MS = 3_000L
        const val START_DEADLINE_MS = 12_000L

        /** The belt brakes at roughly 0.7 km/h per second, so the confirm window grows with speed. */
        fun stopDeadlineMs(fromKmh: Double?): Long {
            val kmh = maxOf(0.0, fromKmh ?: WalkingPadSpeed.MAX.kmh)
            return (maxOf(6.0, 3.0 + kmh * 1.5) * 1000).toLong()
        }
    }

    private sealed interface Phase {
        data object Observing : Phase
        data class Starting(val since: Long) : Phase
        data class Stopping(val since: Long, val acknowledged: Boolean) : Phase
        data class StopNotConfirmed(val since: Long) : Phase
    }

    private var phase: Phase = Phase.Observing
    var latest: WalkingPadStatus? = null
        private set
    var latestAt: Long? = null
        private set

    fun isFresh(now: Long): Boolean = latestAt?.let { now - it <= STALE_AFTER_MS } ?: false

    fun state(now: Long): BeltState = when (phase) {
        is Phase.Stopping -> BeltState.Stopping
        is Phase.StopNotConfirmed -> BeltState.StopNotConfirmed
        is Phase.Starting -> BeltState.Starting
        Phase.Observing -> {
            val speed = latest?.speedKmh
            when {
                !isFresh(now) || speed == null -> BeltState.Unknown
                speed > 0 -> BeltState.Running(speed)
                else -> BeltState.Idle
            }
        }
    }

    fun canStart(now: Long) = state(now) == BeltState.Idle
    fun canChangeSpeed(now: Long) = state(now) is BeltState.Running

    /** Feeds one fresh status. Returns Confirmed when it completes a STOP. */
    fun ingest(status: WalkingPadStatus, now: Long): StopOutcome? {
        latest = status
        latestAt = now
        val moving = (status.speedKmh ?: 0.0) > 0
        return when (val p = phase) {
            Phase.Observing -> null
            is Phase.Starting -> {
                if (moving || now - p.since > START_DEADLINE_MS) phase = Phase.Observing
                null
            }
            is Phase.Stopping -> {
                if (!p.acknowledged || status.speedKmh != 0.0) return null
                phase = Phase.Observing
                StopOutcome.Confirmed(now - p.since)
            }
            is Phase.StopNotConfirmed -> {
                if (status.speedKmh != 0.0) return null
                phase = Phase.Observing
                StopOutcome.Confirmed(now - p.since)
            }
        }
    }

    fun startSent(now: Long) {
        phase = Phase.Starting(now)
    }

    fun startFailed() {
        if (phase is Phase.Starting) phase = Phase.Observing
    }

    /** Always accepted. A repeated STOP keeps the original start of the stop window. */
    fun stopRequested(now: Long) {
        phase = when (val p = phase) {
            is Phase.Stopping -> return
            is Phase.StopNotConfirmed -> Phase.Stopping(p.since, acknowledged = false)
            else -> Phase.Stopping(now, acknowledged = false)
        }
    }

    fun stopAcknowledged() {
        (phase as? Phase.Stopping)?.let { phase = it.copy(acknowledged = true) }
    }

    fun stopDeadlinePassed() {
        (phase as? Phase.Stopping)?.let { phase = Phase.StopNotConfirmed(it.since) }
    }

    /** App left the screen or the link was torn down: forget telemetry, keep a pending STOP visible. */
    fun reset() {
        latest = null
        latestAt = null
        phase = when (val p = phase) {
            is Phase.Stopping -> Phase.StopNotConfirmed(p.since)
            is Phase.StopNotConfirmed -> p
            else -> Phase.Observing
        }
    }
}
