package dev.chudo.walkingpad.remote

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import dev.chudo.walkingpad.miio.MiioToken
import dev.chudo.walkingpad.miio.RemoteController
import dev.chudo.walkingpad.miio.WalkingPadSpeed

/** Holds the remote for the activity's lifetime. All calls happen on the main thread. */
class RemoteViewModel(app: Application) : AndroidViewModel(app) {
    val settings = SettingsStore(app)
    val remote = RemoteController(
        configuration = settings.configuration(),
        speedCap = settings.load().speedCap,
        scope = viewModelScope,
    )

    /** Returns an error message, or null when saved and reconnected. */
    fun save(host: String, deviceIdText: String, tokenText: String, capHalfSteps: Int): String? {
        val trimmedHost = host.trim()
        if (trimmedHost.isEmpty()) return "Enter the treadmill's IP address."
        val didText = deviceIdText.trim()
        val deviceId = if (didText.isEmpty()) null else didText.toLongOrNull()?.takeIf { it in 0..0xFFFFFFFFL }
            ?: return "The device ID is a number, e.g. 123456789 (Mi Home calls it DID)."
        val hasToken = settings.load().hasToken
        val tokenHex = when {
            tokenText.isNotBlank() -> tokenText.trim().takeIf { MiioToken.fromHex(it) != null }
                ?: return "The token must be exactly 32 hex characters."
            hasToken -> null
            else -> return "Paste the token once. It is stored encrypted on this phone."
        }
        val cap = WalkingPadSpeed.of(capHalfSteps) ?: return "Invalid speed cap."
        settings.save(trimmedHost, deviceId, cap, tokenHex)
        val config = settings.configuration() ?: return "Could not read the stored token. Paste it again."
        remote.configure(config, cap)
        return null
    }

    override fun onCleared() {
        remote.deactivate()
    }
}
