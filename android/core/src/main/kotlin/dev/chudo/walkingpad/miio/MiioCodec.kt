package dev.chudo.walkingpad.miio

import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/** The device token: 16 bytes, the key to every packet. Never printed, never logged. */
class MiioToken private constructor(private val raw: ByteArray) {
    internal val bytes: ByteArray get() = raw.copyOf()

    override fun toString() = "MiioToken(<redacted>)"
    override fun equals(other: Any?) = other is MiioToken && raw.contentEquals(other.raw)
    override fun hashCode() = raw.contentHashCode()

    companion object {
        /** Exactly 32 hex characters (surrounding whitespace allowed), else null. */
        fun fromHex(hex: String): MiioToken? {
            val h = hex.trim().lowercase()
            if (h.length != 32 || !h.all { it in '0'..'9' || it in 'a'..'f' }) return null
            return MiioToken(ByteArray(16) { h.substring(it * 2, it * 2 + 2).toInt(16).toByte() })
        }
    }
}

data class MiioHeader(val length: Int, val deviceId: Long, val stamp: Long)

class MiioCodecException(val kind: Kind) : Exception(kind.name) {
    enum class Kind { TooShort, BadMagic, LengthMismatch, ChecksumMismatch, DecryptFailed, NotJson }
}

/**
 * miIO framing (same as the Swift `MiIOCodec` and python-miio): 32-byte header
 * `2131 | length u16 | 0 u32 | device id u32 | stamp u32 | MD5 checksum 16`, then the payload
 * encrypted with AES-128-CBC/PKCS#7, key = MD5(token), IV = MD5(key + token).
 * Checksum = MD5(header[0..16] + token + ciphertext).
 */
object MiioCodec {
    const val MAGIC = 0x2131
    const val HEADER_LENGTH = 32

    val helloPacket: ByteArray
        get() = byteArrayOf(0x21, 0x31, 0x00, 0x20) + ByteArray(28) { 0xFF.toByte() }

    fun md5(data: ByteArray): ByteArray = MessageDigest.getInstance("MD5").digest(data)

    fun keyIv(token: MiioToken): Pair<ByteArray, ByteArray> {
        val t = token.bytes
        val key = md5(t)
        return key to md5(key + t)
    }

    fun header(packet: ByteArray): MiioHeader {
        if (packet.size < HEADER_LENGTH) throw MiioCodecException(MiioCodecException.Kind.TooShort)
        if (u16(packet, 0) != MAGIC) throw MiioCodecException(MiioCodecException.Kind.BadMagic)
        val length = u16(packet, 2)
        if (length != packet.size) throw MiioCodecException(MiioCodecException.Kind.LengthMismatch)
        return MiioHeader(length, u32(packet, 8), u32(packet, 12))
    }

    fun buildRequest(payload: ByteArray, deviceId: Long, stamp: Long, token: MiioToken): ByteArray {
        val (key, iv) = keyIv(token)
        val encrypted = aes(Cipher.ENCRYPT_MODE, payload, key, iv)
        val head = ByteArray(16)
        put16(head, 0, MAGIC)
        put16(head, 2, HEADER_LENGTH + encrypted.size)
        put32(head, 4, 0)
        put32(head, 8, deviceId)
        put32(head, 12, stamp)
        return head + md5(head + token.bytes + encrypted) + encrypted
    }

    /** Checks the checksum, decrypts, strips trailing NULs. A wrong token fails the checksum. */
    fun openReply(packet: ByteArray, token: MiioToken): Pair<MiioHeader, ByteArray> {
        val header = header(packet)
        val encrypted = packet.copyOfRange(HEADER_LENGTH, packet.size)
        val expected = md5(packet.copyOfRange(0, 16) + token.bytes + encrypted)
        if (!MessageDigest.isEqual(expected, packet.copyOfRange(16, 32))) {
            throw MiioCodecException(MiioCodecException.Kind.ChecksumMismatch)
        }
        val (key, iv) = keyIv(token)
        val plain = try {
            aes(Cipher.DECRYPT_MODE, encrypted, key, iv)
        } catch (e: Exception) {
            throw MiioCodecException(MiioCodecException.Kind.DecryptFailed)
        }
        var end = plain.size
        while (end > 0 && plain[end - 1] == 0.toByte()) end--
        return header to plain.copyOfRange(0, end)
    }

    private fun aes(mode: Int, data: ByteArray, key: ByteArray, iv: ByteArray): ByteArray =
        Cipher.getInstance("AES/CBC/PKCS5Padding")
            .apply { init(mode, SecretKeySpec(key, "AES"), IvParameterSpec(iv)) }
            .doFinal(data)

    private fun u16(b: ByteArray, o: Int) = ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)
    private fun u32(b: ByteArray, o: Int): Long =
        ((b[o].toLong() and 0xFF) shl 24) or ((b[o + 1].toLong() and 0xFF) shl 16) or
            ((b[o + 2].toLong() and 0xFF) shl 8) or (b[o + 3].toLong() and 0xFF)
    private fun put16(b: ByteArray, o: Int, v: Int) {
        b[o] = (v shr 8).toByte(); b[o + 1] = v.toByte()
    }
    private fun put32(b: ByteArray, o: Int, v: Long) {
        b[o] = (v shr 24).toByte(); b[o + 1] = (v shr 16).toByte(); b[o + 2] = (v shr 8).toByte(); b[o + 3] = v.toByte()
    }
}

/** One decrypted reply. `result` and `error` are raw JSON; the caller decides what they mean. */
data class MiioReply(val id: Int, val result: JsonElement?, val error: ErrorBody?) {
    data class ErrorBody(val code: Int, val message: String)

    /** `["ok"]`, `"ok"`, or an echo of a set value (`set_mode [1]` answers `[1]`, W-15). */
    val isAcknowledged: Boolean
        get() {
            if (error != null) return false
            return when (val r = result) {
                is JsonPrimitive -> r.isString && r.content == "ok"
                is JsonArray -> r.isNotEmpty() && r.none { it is JsonPrimitive && it.isString && it.content == "error" }
                else -> false
            }
        }

    /** The first array element as a string (`["on"]` -> "on"), or the value itself if it is a string. */
    val firstString: String?
        get() {
            val first = (result as? JsonArray)?.firstOrNull() ?: result
            return (first as? JsonPrimitive)?.takeIf { it.isString }?.content
        }

    companion object {
        fun decode(plain: ByteArray): MiioReply = try {
            val obj = Json.parseToJsonElement(plain.decodeToString()) as JsonObject
            val id = (obj["id"] as JsonPrimitive).intOrNull ?: throw IllegalArgumentException("id")
            val error = (obj["error"] as? JsonObject)?.let {
                ErrorBody((it["code"] as? JsonPrimitive)?.intOrNull ?: 0, (it["message"] as? JsonPrimitive)?.contentOrNull ?: "")
            }
            MiioReply(id, obj["result"]?.takeIf { it !is JsonNull }, error)
        } catch (e: Exception) {
            throw MiioCodecException(MiioCodecException.Kind.NotJson)
        }
    }
}
