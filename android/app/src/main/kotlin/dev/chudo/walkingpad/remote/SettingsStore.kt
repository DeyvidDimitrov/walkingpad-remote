package dev.chudo.walkingpad.remote

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import dev.chudo.walkingpad.miio.MiioToken
import dev.chudo.walkingpad.miio.RemoteController
import dev.chudo.walkingpad.miio.WalkingPadMiioClient
import dev.chudo.walkingpad.miio.WalkingPadSpeed
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * IP, device ID and speed cap in SharedPreferences; the token encrypted with an AES key that lives
 * in the Android Keystore and never leaves this phone (backups are disabled in the manifest).
 */
class SettingsStore(context: Context) {
    data class Values(val host: String, val deviceId: Long?, val speedCap: WalkingPadSpeed, val hasToken: Boolean)

    private val prefs = context.getSharedPreferences("walkingpad", Context.MODE_PRIVATE)

    fun load() = Values(
        host = prefs.getString(KEY_HOST, "") ?: "",
        deviceId = prefs.getLong(KEY_DID, -1).takeIf { it >= 0 },
        speedCap = WalkingPadSpeed.of(prefs.getInt(KEY_CAP, RemoteController.DEFAULT_SPEED_CAP.halfSteps))
            ?: RemoteController.DEFAULT_SPEED_CAP,
        hasToken = prefs.contains(KEY_TOKEN),
    )

    fun configuration(): WalkingPadMiioClient.Config? {
        val values = load()
        if (values.host.isBlank()) return null
        val token = prefs.getString(KEY_TOKEN, null)?.let(TokenVault::decrypt)?.let(MiioToken::fromHex) ?: return null
        return WalkingPadMiioClient.Config(host = values.host, expectedDeviceId = values.deviceId, token = token)
    }

    /** `tokenHex` null keeps the stored token. */
    fun save(host: String, deviceId: Long?, speedCap: WalkingPadSpeed, tokenHex: String?) {
        prefs.edit().apply {
            putString(KEY_HOST, host)
            if (deviceId == null) remove(KEY_DID) else putLong(KEY_DID, deviceId)
            putInt(KEY_CAP, speedCap.halfSteps)
            if (tokenHex != null) putString(KEY_TOKEN, TokenVault.encrypt(tokenHex.trim().lowercase()))
        }.apply()
    }

    private companion object {
        const val KEY_HOST = "miio.host"
        const val KEY_DID = "miio.deviceID"
        const val KEY_CAP = "miio.speedCapHalfSteps"
        const val KEY_TOKEN = "miio.token"
    }
}

private object TokenVault {
    private const val ALIAS = "walkingpad.miio.token"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key()) }
        return Base64.encodeToString(cipher.iv + cipher.doFinal(plain.toByteArray()), Base64.NO_WRAP)
    }

    fun decrypt(stored: String): String? = try {
        val all = Base64.decode(stored, Base64.NO_WRAP)
        val cipher = Cipher.getInstance(TRANSFORMATION).apply {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, all.copyOfRange(0, 12)))
        }
        String(cipher.doFinal(all.copyOfRange(12, all.size)))
    } catch (_: Exception) {
        null
    }
}
