package dev.chudo.walkingpad.remote

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.chudo.walkingpad.miio.BeltState
import dev.chudo.walkingpad.miio.RemoteController
import dev.chudo.walkingpad.miio.StopOutcome
import java.util.Locale
import kotlinx.coroutines.delay

private val Teal = Color(0xFF0A6F80)
private val Green = Color(0xFF1FCB86)
private val StopRed = Color(0xFFD32F2F)
private val Warn = Color(0xFFE65100)

private fun Double.one() = String.format(Locale.ROOT, "%.1f", this)

@Composable
fun WalkingPadApp(model: RemoteViewModel) {
    val colors = if (isSystemInDarkTheme()) darkColorScheme(primary = Green, secondary = Teal) else lightColorScheme(primary = Teal, secondary = Green)
    MaterialTheme(colorScheme = colors) {
        var showSettings by rememberSaveable { mutableStateOf(model.remote.configuration == null) }
        if (showSettings) {
            SettingsScreen(model, onDone = { showSettings = false })
        } else {
            RemoteScreen(model.remote, onOpenSettings = { showSettings = true })
        }
    }
}

/**
 * The remote. STOP is always visible and always does something. START only on a fresh idle belt,
 * - / + only while running. Every number is device-reported; stale values are dimmed and the belt
 * state turns UNKNOWN.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RemoteScreen(remote: RemoteController, onOpenSettings: () -> Unit) {
    val revision by remote.revision.collectAsState()
    var now by remember { mutableLongStateOf(remote.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            now = remote.now()
            delay(250)
        }
    }
    val haptics = LocalHapticFeedback.current
    @Suppress("UNUSED_EXPRESSION") revision // read so every state change redraws
    val belt = remote.belt(now)
    val fresh = remote.isFresh(now)
    val status = remote.status

    Scaffold(
        topBar = {
            CenterAlignedTopAppBar(
                title = { Text("WalkingPad") },
                actions = { IconButton(onClick = onOpenSettings) { Icon(Icons.Filled.Settings, contentDescription = "Settings") } },
            )
        },
    ) { padding ->
        Column(
            Modifier.padding(padding).padding(horizontal = 16.dp, vertical = 8.dp).fillMaxSize().verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            ConnectionLine(remote.connection, fresh)
            StopOutcomeBanner(remote.lastStopOutcome)
            BeltBadge(belt)

            Text(
                text = if (fresh) status?.speedKmh?.one() ?: "-" else "-",
                fontSize = 88.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = remote.speedTarget?.let { "km/h  ->  ${it.kmh.one()}" } ?: "km/h",
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )

            Column(Modifier.alpha(if (fresh) 1f else 0.4f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row {
                    Stat("Time", status?.elapsedSeconds?.let(::clock), Modifier.weight(1f))
                    Stat("Distance", status?.distanceMeters?.let { "$it m" }, Modifier.weight(1f))
                }
                Row {
                    Stat("Steps", status?.steps?.toString(), Modifier.weight(1f))
                    Stat("Calories", status?.kcal?.let { "${it.one()} kcal" }, Modifier.weight(1f))
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
                OutlinedButton(onClick = remote::speedDown, enabled = remote.canChangeSpeed(-1, now), modifier = Modifier.weight(1f).height(56.dp)) {
                    Text("-", fontSize = 28.sp, fontWeight = FontWeight.Bold)
                }
                FilledTonalButton(onClick = remote::start, enabled = remote.canStart(now), modifier = Modifier.weight(1f).height(56.dp)) {
                    Text("START", fontSize = 18.sp, fontWeight = FontWeight.Bold)
                }
                OutlinedButton(onClick = remote::speedUp, enabled = remote.canChangeSpeed(1, now), modifier = Modifier.weight(1f).height(56.dp)) {
                    Text("+", fontSize = 28.sp, fontWeight = FontWeight.Bold)
                }
            }

            Button(
                onClick = {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    remote.stop()
                },
                colors = ButtonDefaults.buttonColors(containerColor = StopRed, contentColor = Color.White),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth().height(120.dp),
            ) {
                Text("STOP", fontSize = 44.sp, fontWeight = FontWeight.Black)
            }

            remote.message?.let { Text(it, color = Warn, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodySmall) }
            Spacer(Modifier.height(8.dp))
            Text(
                "If this phone loses Wi-Fi, the belt keeps running. Step off or use the treadmill's power switch. " +
                    "Speed cap ${remote.speedCap.kmh.one()} km/h.",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
    }
}

private fun clock(seconds: Int): String {
    val h = seconds / 3600
    val m = seconds % 3600 / 60
    val s = seconds % 60
    return if (h > 0) String.format(Locale.ROOT, "%d:%02d:%02d", h, m, s) else String.format(Locale.ROOT, "%d:%02d", m, s)
}

@Composable
private fun Stat(title: String, value: String?, modifier: Modifier = Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(value ?: "-", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun BeltBadge(belt: BeltState) {
    val (text, color) = when (belt) {
        BeltState.Unknown -> "UNKNOWN" to Warn
        BeltState.Idle -> "STOPPED" to MaterialTheme.colorScheme.onSurfaceVariant
        BeltState.Starting -> "STARTING..." to Color(0xFF1565C0)
        is BeltState.Running -> "RUNNING" to Color(0xFF2E7D32)
        BeltState.Stopping -> "STOPPING..." to StopRed
        BeltState.StopNotConfirmed -> "STOP NOT CONFIRMED" to StopRed
    }
    Text(
        text,
        color = color,
        fontWeight = FontWeight.Bold,
        modifier = Modifier.background(color.copy(alpha = 0.15f), RoundedCornerShape(50)).padding(horizontal = 14.dp, vertical = 6.dp),
    )
}

@Composable
private fun ConnectionLine(connection: RemoteController.Connection, fresh: Boolean) {
    val (text, color) = when (connection) {
        RemoteController.Connection.NotConfigured -> "Not set up. Open Settings." to Warn
        RemoteController.Connection.Idle -> "Paused" to MaterialTheme.colorScheme.onSurfaceVariant
        RemoteController.Connection.Connecting -> "Connecting..." to MaterialTheme.colorScheme.onSurfaceVariant
        RemoteController.Connection.Connected -> if (fresh) "Live" to Color(0xFF2E7D32) else "Waiting for the treadmill..." to Warn
        is RemoteController.Connection.Failed -> connection.reason to Warn
    }
    Text(text, color = color, style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center)
}

@Composable
private fun StopOutcomeBanner(outcome: StopOutcome?) {
    when (outcome) {
        is StopOutcome.Confirmed -> Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = Color(0xFF2E7D32))
            Text(" Stopped (${(outcome.afterMs / 1000.0).one()} s)", color = Color(0xFF2E7D32), fontWeight = FontWeight.Bold)
        }
        StopOutcome.NotConfirmed -> RedBanner("STOP NOT CONFIRMED. Use the treadmill's power switch or step off.")
        is StopOutcome.NotSent -> RedBanner(outcome.reason)
        null -> Unit
    }
}

@Composable
private fun RedBanner(text: String) {
    Text(
        text,
        color = Color.White,
        fontWeight = FontWeight.Bold,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().background(StopRed, RoundedCornerShape(10.dp)).padding(10.dp),
    )
}

/** Connection settings. The token is stored encrypted and never shown again. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(model: RemoteViewModel, onDone: () -> Unit) {
    val stored = remember { model.settings.load() }
    var host by rememberSaveable { mutableStateOf(stored.host) }
    var deviceId by rememberSaveable { mutableStateOf(stored.deviceId?.toString() ?: "") }
    var token by remember { mutableStateOf("") }
    var cap by rememberSaveable { mutableIntStateOf(stored.speedCap.halfSteps) }
    var error by remember { mutableStateOf<String?>(null) }
    val canLeave = model.remote.configuration != null
    BackHandler(enabled = canLeave, onBack = onDone)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Settings") },
                navigationIcon = {
                    if (canLeave) IconButton(onClick = onDone) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") }
                },
                actions = {
                    TextButton(onClick = {
                        error = model.save(host, deviceId, token, cap)
                        if (error == null) {
                            token = ""
                            onDone()
                        }
                    }) { Text("Save") }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier.padding(padding).padding(16.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("Treadmill on your Wi-Fi", style = MaterialTheme.typography.titleMedium)
            OutlinedTextField(
                value = host, onValueChange = { host = it }, singleLine = true,
                label = { Text("IP address") }, placeholder = { Text("e.g. 192.168.1.50") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = deviceId, onValueChange = { deviceId = it.filter(Char::isDigit) }, singleLine = true,
                label = { Text("Device ID (from Mi Home)") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth(),
            )
            Hint("Reserve this IP for the treadmill in your router so it does not change. The device ID makes the app refuse any other device at that address.")

            OutlinedTextField(
                value = token, onValueChange = { token = it }, singleLine = true,
                label = { Text("Token") },
                placeholder = { Text(if (stored.hasToken) "Stored. Leave empty to keep it" else "32 hex characters") },
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
                textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
                modifier = Modifier.fillMaxWidth(),
            )
            Hint("From your Mi Home account (Xiaomi Cloud Tokens Extractor). Stored encrypted on this phone only.")

            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Speed cap: ${(cap / 2.0).one()} km/h", modifier = Modifier.weight(1f))
                OutlinedButton(onClick = { if (cap > 4) cap-- }, enabled = cap > 4) { Text("-") }
                Spacer(Modifier.padding(4.dp))
                OutlinedButton(onClick = { if (cap < 12) cap++ }, enabled = cap < 12) { Text("+") }
            }
            Hint("+ never goes above this. The treadmill's maximum is 6.0 km/h.")

            error?.let { Text(it, color = StopRed) }
        }
    }
}

@Composable
private fun Hint(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}
