package dev.chudo.walkingpad.miio

import java.util.Collections
import java.util.concurrent.Executors
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

// Same vectors as the Swift tests: produced with pycryptodome by the codec in tools/miio. Dummy token and device ID.
private object Vectors {
    val token = MiioToken.fromHex("00112233445566778899aabbccddeeff")!!
    const val DID = 123_456_789L
    const val KEY = "6e8311168ee16d6aa1aa48c64145003c"
    const val IV = "6f434fa9acd75da73e5fb999f641cda2"
    const val REQUEST = "2131006000000000075bcd15000003e97852493b4dd66616aee0ff337b7b64035e71ab5e5d74aa6dcab7a3bcb4810cb998b2d8e0f3c1e2e6af15f324c16af515ed2d270e29f9ca13f6671c856c0f0bfb0080bde185f83b7c30f3481288c14fc7"
    const val REPLY = "2131009000000000075bcd15000003ea93611d729a48d8a797764e5720629cb8a122d0f0027128dd8d311866c8f17b15f246819afe5508056ab97d754308458cbef39d93af5da8c35a30d9871e3b91fa1cd79be3cd1de090dfbc2007ddf8729e9af3777aa34d52257d10127688de5982079ea0f53afffc6e3fbb4892662845dfbfaa9073ed0f03fae77d0d10271c9fa7"
}

private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
private fun String.unhex() = ByteArray(length / 2) { substring(it * 2, it * 2 + 2).toInt(16).toByte() }

class MiioCodecTest {
    @Test fun keyAndIvMatchPython() {
        val (key, iv) = MiioCodec.keyIv(Vectors.token)
        assertEquals(Vectors.KEY, key.hex())
        assertEquals(Vectors.IV, iv.hex())
    }

    @Test fun requestPacketIsByteIdenticalToPython() {
        val packet = MiioCodec.buildRequest(MiioRequest.StatusAll.payload(12345), Vectors.DID, 1001, Vectors.token)
        assertEquals(Vectors.REQUEST, packet.hex())
    }

    @Test fun replyFromPythonOpensAndParses() {
        val (header, plain) = MiioCodec.openReply(Vectors.REPLY.unhex(), Vectors.token)
        assertEquals(Vectors.DID, header.deviceId)
        assertEquals(1002L, header.stamp)
        val reply = MiioReply.decode(plain)
        assertEquals(12345, reply.id)
        assertNull(reply.error)
        assertTrue(reply.isAcknowledged)
        val status = WalkingPadStatus.fromAllResult(reply.result)
        assertEquals(WalkingPadStatus(mode = 1, speedKmh = 2.0, elapsedSeconds = 12, distanceMeters = 10, calories = 740, steps = 29), status)
        assertEquals(0.74, status!!.kcal)
    }

    @Test fun tamperedOrWrongTokenIsRejected() {
        val tampered = Vectors.REPLY.unhex().also { it[40] = (it[40].toInt() xor 1).toByte() }
        assertEquals(MiioCodecException.Kind.ChecksumMismatch, assertFailsWith<MiioCodecException> { MiioCodec.openReply(tampered, Vectors.token) }.kind)
        val other = MiioToken.fromHex("ffeeddccbbaa99887766554433221100")!!
        assertEquals(MiioCodecException.Kind.ChecksumMismatch, assertFailsWith<MiioCodecException> { MiioCodec.openReply(Vectors.REPLY.unhex(), other) }.kind)
        val short = Vectors.REPLY.unhex().let { it.copyOf(it.size - 1) }
        assertEquals(MiioCodecException.Kind.LengthMismatch, assertFailsWith<MiioCodecException> { MiioCodec.openReply(short, Vectors.token) }.kind)
    }

    @Test fun helloAndTokenHygiene() {
        assertEquals("21310020" + "ff".repeat(28), MiioCodec.helloPacket.hex())
        assertNull(MiioToken.fromHex("short"))
        assertNull(MiioToken.fromHex("zz".repeat(16)))
        assertEquals("MiioToken(<redacted>)", Vectors.token.toString())
    }

    @Test fun deviceErrorIsNotAnAcknowledgement() {
        val refused = MiioReply.decode("""{"id":7,"error":{"code":-5000,"message":"not_supported"},"exe_time":551}""".encodeToByteArray())
        assertFalse(refused.isAcknowledged)
        assertEquals(-5000, refused.error?.code)
        assertTrue(MiioReply.decode("""{"id":8,"result":[1],"exe_time":425}""".encodeToByteArray()).isAcknowledged)
        assertEquals("on", MiioReply.decode("""{"id":9,"result":["on"]}""".encodeToByteArray()).firstString)
    }
}

class MiioRequestTest {
    private fun p(r: MiioRequest) = r.payload(1).let { it.copyOf(it.size - 1).decodeToString() }

    @Test fun payloadsAreExactlyTheVerifiedCommands() {
        assertEquals("""{"id":1,"method":"get_prop","params":["all"]}""", p(MiioRequest.StatusAll))
        assertEquals("""{"id":1,"method":"get_prop","params":["start_speed"]}""", p(MiioRequest.Property(ReadableProperty.StartSpeed)))
        assertEquals("""{"id":1,"method":"set_power","params":["on"]}""", p(MiioRequest.PowerOn))
        assertEquals("""{"id":1,"method":"set_mode","params":[1]}""", p(MiioRequest.ManualMode))
        assertEquals("""{"id":1,"method":"set_state","params":["run"]}""", p(MiioRequest.Run))
        assertEquals("""{"id":1,"method":"set_state","params":["stop"]}""", p(MiioRequest.Stop))
        assertEquals("""{"id":1,"method":"set_speed","params":[2.5]}""", p(MiioRequest.Speed(WalkingPadSpeed.ofKmh(2.5)!!)))
        assertEquals("""{"id":1,"method":"set_speed","params":[1.0]}""", p(MiioRequest.Speed(WalkingPadSpeed.ofKmh(1.0)!!)))
        assertEquals(0.toByte(), MiioRequest.StatusAll.payload(1).last())
    }

    @Test fun speedOutsideRangeOrOffStepCannotBeExpressed() {
        for (bad in listOf(0.0, 0.25, 1.25, 6.5, 7.0, -1.0, Double.NaN, Double.POSITIVE_INFINITY)) {
            assertNull(WalkingPadSpeed.ofKmh(bad), "$bad")
        }
        assertEquals(WalkingPadSpeed.MIN, WalkingPadSpeed.ofKmh(0.5))
        assertEquals(WalkingPadSpeed.MAX, WalkingPadSpeed.ofKmh(6.0))
        val range = WalkingPadSpeed.ofKmh(1.0)!!..WalkingPadSpeed.ofKmh(2.5)!!
        assertNull(WalkingPadSpeed.ofKmh(2.5)!!.stepped(1, range))
        assertNull(WalkingPadSpeed.ofKmh(1.0)!!.stepped(-1, range))
        assertEquals(WalkingPadSpeed.ofKmh(2.5), WalkingPadSpeed.ofKmh(2.0)!!.stepped(1, range))
    }

    @Test fun onlyMotorCommandsAreFlagged() {
        assertFalse(MiioRequest.StatusAll.isMotorCommand || MiioRequest.Info.isMotorCommand)
        assertTrue(MiioRequest.Stop.isMotorCommand && MiioRequest.Run.isMotorCommand)
    }
}

class RemoteSafetyTest {
    private val t0 = 1_000_000L
    private fun status(sp: Double, mode: Int = 1) = WalkingPadStatus(mode, sp, 0, 0, 0, 0)

    @Test fun unknownUntilFreshTelemetryAndStaleBecomesUnknown() {
        val s = RemoteSafety()
        assertEquals(BeltState.Unknown, s.state(t0)); assertFalse(s.canStart(t0))
        s.ingest(status(0.0), t0)
        assertEquals(BeltState.Idle, s.state(t0)); assertTrue(s.canStart(t0))
        assertEquals(BeltState.Unknown, s.state(t0 + 4_000)); assertFalse(s.canStart(t0 + 4_000))
    }

    @Test fun startOnlyOnceAndSpeedOnlyWhileRunning() {
        val s = RemoteSafety()
        s.ingest(status(0.0), t0)
        assertFalse(s.canChangeSpeed(t0))
        s.startSent(t0)
        assertEquals(BeltState.Starting, s.state(t0)); assertFalse(s.canStart(t0)); assertFalse(s.canChangeSpeed(t0))
        s.ingest(status(0.0), t0 + 2_000)
        assertEquals(BeltState.Starting, s.state(t0 + 2_000))
        s.ingest(status(0.4), t0 + 4_000)
        assertEquals(BeltState.Running(0.4), s.state(t0 + 4_000)); assertTrue(s.canChangeSpeed(t0 + 4_000))
    }

    @Test fun startThatNeverMovesTimesOut() {
        val s = RemoteSafety()
        s.ingest(status(0.0), t0)
        s.startSent(t0)
        s.ingest(status(0.0), t0 + 13_000)
        assertEquals(BeltState.Idle, s.state(t0 + 13_000))
    }

    @Test fun stopNeedsAcknowledgementAndSpeedZero() {
        val s = RemoteSafety()
        s.ingest(status(2.0), t0)
        s.stopRequested(t0)
        assertEquals(BeltState.Stopping, s.state(t0)); assertFalse(s.canStart(t0))
        assertNull(s.ingest(status(0.0), t0 + 1_000)) // speed 0 but no ack yet
        s.stopAcknowledged()
        assertNull(s.ingest(status(1.2), t0 + 2_000))
        assertEquals(StopOutcome.Confirmed(3_000), s.ingest(status(0.0), t0 + 3_000))
        assertEquals(BeltState.Idle, s.state(t0 + 3_000))
    }

    @Test fun unconfirmedStopStaysVisibleUntilSpeedZero() {
        val s = RemoteSafety()
        s.ingest(status(2.0), t0)
        s.stopRequested(t0)
        s.stopDeadlinePassed()
        assertEquals(BeltState.StopNotConfirmed, s.state(t0 + 9_000))
        s.reset() // backgrounding must not hide it
        assertEquals(BeltState.StopNotConfirmed, s.state(t0 + 9_000))
        assertNull(s.ingest(status(2.0), t0 + 10_000))
        assertEquals(StopOutcome.Confirmed(11_000), s.ingest(status(0.0), t0 + 11_000))
    }

    @Test fun resetForgetsTelemetry() {
        val s = RemoteSafety()
        s.ingest(status(2.0), t0)
        s.reset()
        assertEquals(BeltState.Unknown, s.state(t0))
    }

    @Test fun stopDeadlineGrowsWithSpeed() {
        assertEquals(6_000, RemoteSafety.stopDeadlineMs(0.0))
        assertEquals(9_000, RemoteSafety.stopDeadlineMs(4.0))
        assertEquals(12_000, RemoteSafety.stopDeadlineMs(null))
    }
}

/**
 * Behaves like the owner's v1 as observed (W-14 ... W-19): RUN is refused outside manual mode,
 * STOP brings speed to 0, set_mode echoes its value. `ignoresStop` simulates a lost STOP.
 */
class FakeTreadmill : MiioLinkFactory {
    @Volatile var did = Vectors.DID
    @Volatile var replyToken: MiioToken? = null
    @Volatile var power = "off"
    @Volatile var mode = 2
    @Volatile var speed = 0.0
    @Volatile var ignoresStop = false
    private var stamp = 5000L
    val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
    val motorLog: List<String> get() = synchronized(log) { log.filter { it.startsWith("set_") } }
    private val device = Executors.newSingleThreadExecutor()

    override fun open(host: String, port: Int, onDatagram: (ByteArray) -> Unit) = object : MiioDatagramLink {
        override fun send(bytes: ByteArray) = device.execute { handle(bytes)?.let(onDatagram) }
        override fun close() {}
    }

    private fun render(v: Any?): String = when (v) {
        is JsonArray -> v.joinToString(",") { render(it) }
        is JsonPrimitive -> if (v.isString) v.content else v.doubleOrNull?.let { if (it == Math.floor(it)) it.toLong().toString() else it.toString() } ?: v.content
        else -> "?"
    }

    private fun handle(bytes: ByteArray): ByteArray? {
        stamp++
        if (bytes.size == 32) {
            val h = ByteArray(32)
            fun put(o: Int, v: Long) { for (i in 0..3) h[o + i] = (v shr (24 - 8 * i)).toByte() }
            h[0] = 0x21; h[1] = 0x31; h[2] = 0; h[3] = 0x20
            put(8, did); put(12, stamp)
            return h
        }
        val plain = try { MiioCodec.openReply(bytes, Vectors.token).second } catch (_: Exception) { return null }
        val req = Json.parseToJsonElement(plain.decodeToString()) as JsonObject
        val id = (req["id"] as JsonPrimitive).content
        val method = (req["method"] as JsonPrimitive).content
        val params = req["params"] as JsonArray
        val arg = render(params)
        log.add("$method $arg")
        val result = when (method to arg) {
            "get_prop" to "all" -> """"result":["mode:$mode","time:0","sp:$speed","dist:0","cal:0","step:0"]"""
            "get_prop" to "power" -> """"result":["$power"]"""
            "set_power" to "on" -> { power = "on"; """"result":["ok"]""" }
            "set_mode" to "1" -> { mode = 1; """"result":[1]""" }
            "set_state" to "run" -> if (mode == 1) { speed = 2.0; """"result":["ok"]""" } else """"error":{"code":-5000,"message":"not_supported"}"""
            "set_state" to "stop" -> { if (!ignoresStop) speed = 0.0; """"result":["ok"]""" }
            else -> when (method) {
                "get_prop" -> """"result":[0]"""
                "set_speed" -> { speed = arg.toDouble(); """"result":["ok"]""" }
                else -> """"error":{"code":-9999,"message":"unknown"}"""
            }
        }
        val payload = "{\"id\":$id,$result}".encodeToByteArray() + byteArrayOf(0)
        return MiioCodec.buildRequest(payload, did, stamp, replyToken ?: Vectors.token)
    }
}

class RemoteControllerTest {
    private val ui = Executors.newSingleThreadExecutor().asCoroutineDispatcher()

    private fun config(expected: Long? = Vectors.DID) = WalkingPadMiioClient.Config(
        host = "192.0.2.1", expectedDeviceId = expected, token = Vectors.token, requestTimeoutMs = 300, helloTimeoutMs = 300,
    )

    private fun controller(fake: FakeTreadmill, scope: CoroutineScope, cap: Double = 4.0, stopDeadlineMs: Long? = null) = RemoteController(
        configuration = config(),
        speedCap = WalkingPadSpeed.ofKmh(cap)!!,
        scope = scope,
        timing = RemoteController.Timing(pollIntervalMs = 30, speedSpacingMs = 30, stopResendMs = 20, stopDeadlineOverrideMs = stopDeadlineMs),
        clientFactory = { WalkingPadMiioClient(it, fake) },
    )

    /** Runs the test body on the controller's thread, like the Android main thread. */
    private fun onUi(body: suspend CoroutineScope.(CoroutineScope) -> Unit) = runBlocking(ui) {
        val scope = CoroutineScope(SupervisorJob() + ui)
        try { body(scope) } finally { scope.cancel() }
    }

    private suspend fun until(timeoutMs: Long = 3_000, condition: () -> Boolean): Boolean {
        val end = System.nanoTime() / 1_000_000 + timeoutMs
        while (System.nanoTime() / 1_000_000 < end) {
            if (condition()) return true
            delay(10)
        }
        return condition()
    }

    private val RemoteController.running get() = belt() is BeltState.Running
    private val RemoteController.confirmed get() = lastStopOutcome is StopOutcome.Confirmed

    @Test fun wrongDeviceIsRefusedBeforeAnyRequest() = runBlocking {
        val fake = FakeTreadmill().apply { did = 111 }
        val client = WalkingPadMiioClient(config(), fake)
        val e = assertFailsWith<MiioClientException.WrongDevice> { client.send(MiioRequest.StatusAll) }
        assertEquals(111L, e.found)
        assertTrue(fake.log.isEmpty())
    }

    @Test fun wrongTokenIsReported() = runBlocking {
        val fake = FakeTreadmill().apply { replyToken = MiioToken.fromHex("ffeeddccbbaa99887766554433221100") }
        val client = WalkingPadMiioClient(config(expected = null), fake)
        assertFailsWith<MiioClientException.WrongToken> { client.send(MiioRequest.StatusAll) }
        Unit
    }

    @Test fun connectingNeverSendsAMotorCommand() = onUi { scope ->
        val fake = FakeTreadmill()
        val c = controller(fake, scope)
        c.activate()
        assertTrue(until { c.belt() == BeltState.Idle })
        delay(150)
        assertTrue(fake.motorLog.isEmpty())
        c.deactivate()
        assertEquals(BeltState.Unknown, c.belt())
    }

    @Test fun startSequenceIsPowerManualRunAndStopIsConfirmed() = onUi { scope ->
        val fake = FakeTreadmill()
        val c = controller(fake, scope)
        c.activate()
        assertTrue(until { c.canStart() })
        c.start()
        assertTrue(until { c.running })
        assertEquals(listOf("set_power on", "set_mode 1", "set_state run"), fake.motorLog)
        c.stop()
        assertEquals(BeltState.Stopping, c.belt())
        assertTrue(until { c.confirmed })
        assertEquals(BeltState.Idle, c.belt())
        c.deactivate()
    }

    @Test fun unconfirmedStopIsReportedAndClearsOnlyOnSpeedZero() = onUi { scope ->
        val fake = FakeTreadmill()
        val c = controller(fake, scope, stopDeadlineMs = 400)
        c.activate()
        assertTrue(until { c.canStart() })
        c.start()
        assertTrue(until { c.running })
        fake.ignoresStop = true
        c.stop()
        assertTrue(until { c.lastStopOutcome == StopOutcome.NotConfirmed })
        assertEquals(BeltState.StopNotConfirmed, c.belt())
        assertFalse(c.canStart())
        fake.speed = 0.0 // e.g. the owner used the power switch
        assertTrue(until { c.confirmed })
        c.deactivate()
    }

    @Test fun speedStepsWithinCapAndRefusesAbove() = onUi { scope ->
        val fake = FakeTreadmill()
        val c = controller(fake, scope, cap = 2.5)
        c.activate()
        assertTrue(until { c.canStart() })
        assertFalse(c.canChangeSpeed(1)) // not running
        c.start()
        assertTrue(until { c.belt() == BeltState.Running(2.0) })
        c.speedUp()
        assertTrue(until { c.belt() == BeltState.Running(2.5) })
        assertFalse(c.canChangeSpeed(1))
        c.speedUp()
        assertTrue(c.message?.contains("cap") == true)
        assertEquals(1, fake.motorLog.count { it.startsWith("set_speed") })
        c.stop()
        assertTrue(until { c.confirmed })
        c.deactivate()
    }

    @Test fun stopPreemptsAPendingStartSequence() = onUi { scope ->
        val fake = FakeTreadmill()
        val c = controller(fake, scope)
        c.activate()
        assertTrue(until { c.canStart() })
        c.start()
        c.stop() // same turn: the start sequence must not send RUN afterwards
        assertTrue(until { c.confirmed })
        delay(150)
        assertFalse("set_state run" in fake.motorLog)
        c.deactivate()
    }

    @Test fun stopWithoutConnectionSaysUseThePowerSwitch() = onUi { scope ->
        val c = RemoteController(configuration = null, scope = scope)
        c.stop()
        val outcome = assertIs<StopOutcome.NotSent>(c.lastStopOutcome)
        assertTrue("power switch" in outcome.reason)
    }
}
