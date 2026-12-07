package dev.chudo.walkingpad.remote

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver

/**
 * Talks to the treadmill only while the app is visible, like the iOS app: polling starts on
 * ON_START and stops on ON_STOP. Leaving the app never stops the belt, and the screen says so.
 */
class MainActivity : ComponentActivity() {
    private val model: RemoteViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        lifecycle.addObserver(LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> model.remote.activate()
                Lifecycle.Event.ON_STOP -> model.remote.deactivate()
                else -> Unit
            }
        })
        setContent { WalkingPadApp(model) }
    }
}
