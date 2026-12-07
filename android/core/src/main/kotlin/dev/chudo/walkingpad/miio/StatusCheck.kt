package dev.chudo.walkingpad.miio

import kotlin.system.exitProcess
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Read-only check of this Kotlin client against a real treadmill, from a Mac:
 *   ./gradlew :core:run --args="--ip 192.168.1.50 --did 123456789"
 * The token comes from the macOS Keychain (the same item the Swift and Python tools use).
 * Only read requests exist in this file; a motor request is refused before it is built.
 */
fun main(args: Array<String>) = runBlocking {
    fun arg(name: String) = args.toList().zipWithNext().firstOrNull { it.first == name }?.second
    val host = arg("--ip") ?: System.getenv("WALKINGPAD_IP") ?: run {
        println("Needs --ip (or WALKINGPAD_IP)")
        exitProcess(64)
    }
    val did = (arg("--did") ?: System.getenv("WALKINGPAD_DID"))?.toLongOrNull()
    val token = keychainToken() ?: run {
        println("No token in the Keychain. Store it once (you are prompted, nothing is echoed):")
        println("  security add-generic-password -a miio -s chudo/walkingpad/miio-token -w")
        exitProcess(65)
    }
    val client = WalkingPadMiioClient(WalkingPadMiioClient.Config(host = host, expectedDeviceId = did, token = token))
    println("Kotlin miIO client, reads only, target $host")
    try {
        println("hello: DID ${client.handshake()}")
        val reads = listOf(
            MiioRequest.Info, MiioRequest.StatusAll, MiioRequest.Property(ReadableProperty.Power),
            MiioRequest.Property(ReadableProperty.Mode), MiioRequest.Property(ReadableProperty.StartSpeed),
            MiioRequest.Property(ReadableProperty.State),
        )
        for (request in reads) {
            check(!request.isMotorCommand) { "read-only tool" }
            val started = System.nanoTime()
            val reply = client.send(request)
            val ms = (System.nanoTime() - started) / 1_000_000
            val result = reply.result
            when {
                reply.error != null -> println("> ${request.method} ${request.paramsJson}: device error ${reply.error.code} ${reply.error.message} ($ms ms)")
                request == MiioRequest.Info && result is JsonObject -> {
                    // Only harmless identity fields; miIO.info also carries the token, uid and Wi-Fi name.
                    val keep = listOf("model", "fw_ver", "mcu_fw_ver", "hw_ver", "miio_ver")
                    println("> miIO.info: " + keep.mapNotNull { k -> (result[k] as? JsonPrimitive)?.let { "$k ${it.content}" } }.joinToString(", ") + " ($ms ms)")
                }
                request == MiioRequest.StatusAll -> {
                    val s = WalkingPadStatus.fromAllResult(result)
                    println("> status: mode ${s?.mode}, speed ${s?.speedKmh} km/h, time ${s?.elapsedSeconds} s, distance ${s?.distanceMeters} m, steps ${s?.steps}, ${s?.kcal} kcal ($ms ms)")
                }
                else -> println("> ${request.method} ${request.paramsJson}: $result ($ms ms)")
            }
        }
        println("packets sent ${client.packetsSent.get()}, timeouts ${client.timeouts.get()}")
    } catch (e: MiioClientException) {
        println("STOPPED: ${e.message}")
    } finally {
        client.close()
    }
}

private fun keychainToken(): MiioToken? = try {
    val process = ProcessBuilder("/usr/bin/security", "find-generic-password", "-a", "miio", "-s", "chudo/walkingpad/miio-token", "-w")
        .redirectError(ProcessBuilder.Redirect.DISCARD)
        .start()
    val text = process.inputStream.bufferedReader().readText()
    if (process.waitFor() == 0) MiioToken.fromHex(text) else null
} catch (_: Exception) {
    null
}
