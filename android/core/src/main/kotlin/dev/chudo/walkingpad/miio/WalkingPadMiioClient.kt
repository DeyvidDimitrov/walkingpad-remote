package dev.chudo.walkingpad.miio

import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger
import kotlin.random.Random
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

interface MiioDatagramLink {
    fun send(bytes: ByteArray)
    fun close()
}

fun interface MiioLinkFactory {
    fun open(host: String, port: Int, onDatagram: (ByteArray) -> Unit): MiioDatagramLink
}

/**
 * Unicast UDP to the treadmill. Sends run on one background thread (Android forbids network I/O
 * on the main thread), replies are read on another and filtered by source address.
 */
class UdpMiioLink(host: String, private val port: Int, private val onDatagram: (ByteArray) -> Unit) : MiioDatagramLink {
    private val socket = DatagramSocket()
    private val target: InetAddress by lazy { InetAddress.getByName(host) }
    private val sender = Executors.newSingleThreadExecutor { r -> Thread(r, "miio-send").apply { isDaemon = true } }
    @Volatile private var closed = false

    init {
        Thread(::receiveLoop, "miio-receive").apply { isDaemon = true }.start()
    }

    override fun send(bytes: ByteArray) {
        if (closed) return
        try {
            sender.execute {
                try {
                    socket.send(DatagramPacket(bytes, bytes.size, target, port))
                } catch (_: Exception) {
                    // Lost like any UDP packet: the request times out and the caller decides.
                }
            }
        } catch (_: RejectedExecutionException) {
        }
    }

    override fun close() {
        closed = true
        sender.shutdownNow()
        socket.close()
    }

    private fun receiveLoop() {
        val buffer = ByteArray(4096)
        while (!closed) {
            val packet = DatagramPacket(buffer, buffer.size)
            try {
                socket.receive(packet)
            } catch (_: SocketException) {
                if (closed) return else continue
            } catch (_: Exception) {
                continue
            }
            val fromTreadmill = try { packet.address == target && packet.port == port } catch (_: Exception) { false }
            if (fromTreadmill) onDatagram(buffer.copyOf(packet.length))
        }
    }
}

sealed class MiioClientException(message: String) : Exception(message) {
    class NoHelloReply : MiioClientException("The treadmill did not answer. Check that it is on and on the same Wi-Fi as this phone.")
    class WrongDevice(val found: Long, val expected: Long) :
        MiioClientException("Another device answered (ID $found, expected $expected). Check the IP address.")
    class NoReply(val what: String) : MiioClientException("No reply to $what.")
    class WrongToken : MiioClientException("The treadmill rejected the token. Check it in Settings.")
    class NotConnected : MiioClientException("Not connected.")
}

/**
 * miIO request/response client (port of the Swift `WalkingPadMiIOClient`). Replies are matched to
 * requests by id, so a STOP can be in flight while a status poll is too. Thread-safe.
 */
class WalkingPadMiioClient(
    val config: Config,
    private val linkFactory: MiioLinkFactory = MiioLinkFactory { host, port, onDatagram -> UdpMiioLink(host, port, onDatagram) },
) {
    data class Config(
        val host: String,
        val port: Int = 54321,
        /** The device ID from Mi Home. A different device at that IP is refused. */
        val expectedDeviceId: Long?,
        val token: MiioToken,
        val requestTimeoutMs: Long = 1500,
        val helloTimeoutMs: Long = 2000,
    )

    private val lock = Any()
    private var link: MiioDatagramLink? = null
    private var hello: CompletableDeferred<MiioHeader>? = null
    private var stamp = 0L
    private var nextId = Random.nextInt(10_000, 60_000)
    private val pending = ConcurrentHashMap<Int, CompletableDeferred<MiioReply>>()
    private val consecutiveTimeouts = AtomicInteger(0)

    @Volatile var deviceId: Long? = null
        private set
    val packetsSent = AtomicInteger(0)
    val timeouts = AtomicInteger(0)

    /** Hello: learns the device ID and clock, and refuses a device that is not the expected one. */
    suspend fun handshake(): Long {
        val waiter = CompletableDeferred<MiioHeader>()
        synchronized(lock) { hello = waiter }
        ensureLink().send(MiioCodec.helloPacket)
        packetsSent.incrementAndGet()
        val header = withTimeoutOrNull(config.helloTimeoutMs) { waiter.await() } ?: throw MiioClientException.NoHelloReply()
        val expected = config.expectedDeviceId
        if (expected != null && header.deviceId != expected) {
            deviceId = null
            throw MiioClientException.WrongDevice(header.deviceId, expected)
        }
        synchronized(lock) {
            deviceId = header.deviceId
            stamp = header.stamp
        }
        consecutiveTimeouts.set(0)
        return header.deviceId
    }

    /** Sends one request and waits for the reply with the same id. A device error comes back as a reply with `error` set. */
    suspend fun send(request: MiioRequest): MiioReply {
        if (deviceId == null || consecutiveTimeouts.get() >= 2) handshake()
        val (id, bytes) = nextPacket(request) ?: throw MiioClientException.NotConnected()
        val waiter = CompletableDeferred<MiioReply>()
        pending[id] = waiter
        try {
            ensureLink().send(bytes)
            packetsSent.incrementAndGet()
            val reply = withTimeoutOrNull(config.requestTimeoutMs) { waiter.await() }
            if (reply == null) {
                timeouts.incrementAndGet()
                consecutiveTimeouts.incrementAndGet()
                throw MiioClientException.NoReply(request.method)
            }
            consecutiveTimeouts.set(0)
            return reply
        } finally {
            pending.remove(id)
        }
    }

    /** Puts one STOP on the wire right away, without waiting for anything. The caller's confirm loop follows. */
    fun sendStopImmediately(): Boolean {
        val l = synchronized(lock) { link } ?: return false
        val (_, bytes) = nextPacket(MiioRequest.Stop) ?: return false
        l.send(bytes)
        packetsSent.incrementAndGet()
        return true
    }

    fun close() {
        val (l, h) = synchronized(lock) {
            val old = link to hello
            link = null
            hello = null
            deviceId = null
            old
        }
        l?.close()
        h?.completeExceptionally(MiioClientException.NotConnected())
        pending.values.forEach { it.completeExceptionally(MiioClientException.NotConnected()) }
        pending.clear()
    }

    private fun nextPacket(request: MiioRequest): Pair<Int, ByteArray>? = synchronized(lock) {
        val did = deviceId ?: return null
        val id = nextId++
        stamp = (stamp + 1) and 0xFFFFFFFFL
        id to MiioCodec.buildRequest(request.payload(id), did, stamp, config.token)
    }

    private fun ensureLink(): MiioDatagramLink = synchronized(lock) {
        link ?: linkFactory.open(config.host, config.port, ::deliver).also { link = it }
    }

    private fun deliver(bytes: ByteArray) {
        val header = try { MiioCodec.header(bytes) } catch (_: MiioCodecException) { return }
        if (bytes.size == MiioCodec.HEADER_LENGTH) {
            synchronized(lock) { hello }?.complete(header)
            return
        }
        if (header.deviceId != deviceId) return
        try {
            val (_, plain) = MiioCodec.openReply(bytes, config.token)
            synchronized(lock) { stamp = maxOf(stamp, header.stamp) }
            val reply = MiioReply.decode(plain)
            pending[reply.id]?.complete(reply)
        } catch (e: MiioCodecException) {
            if (e.kind == MiioCodecException.Kind.ChecksumMismatch) {
                pending.values.forEach { it.completeExceptionally(MiioClientException.WrongToken()) }
            }
            // Anything else malformed is ignored: the request times out instead.
        }
    }
}
