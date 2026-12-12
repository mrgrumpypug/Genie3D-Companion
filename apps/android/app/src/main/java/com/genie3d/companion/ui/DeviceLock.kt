package com.genie3d.companion.ui

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.network.reconnectExpired

class DeviceLock(
    private val activity: Activity,
    hasSavedDesktop: Boolean,
    private val authorizationChanged: () -> Unit,
) {
    private val preferences = activity.getSharedPreferences("companion_device_lock", Context.MODE_PRIVATE)
    private val authenticators = BiometricManager.Authenticators.BIOMETRIC_STRONG or
        BiometricManager.Authenticators.DEVICE_CREDENTIAL
    private var request: CancellationSignal? = null

    var enabled by mutableStateOf(!preferences.getBoolean("reconnect_opt_out", false))
        private set
    var locked by mutableStateOf(
        enabled && hasSavedDesktop && reconnectExpired(preferences.getLong("backgrounded_at", 0L))
    )
        private set
    var authenticating by mutableStateOf(false)
        private set
    var feedback by mutableStateOf<String?>(null)
        private set

    fun background() {
        preferences.edit().putLong("backgrounded_at", if (locked) 0L else System.currentTimeMillis()).apply()
    }

    fun foreground(hasSavedDesktop: Boolean) {
        val backgroundedAt = preferences.getLong("backgrounded_at", 0L)
        preferences.edit().remove("backgrounded_at").apply()
        if (hasSavedDesktop && backgroundedAt != 0L && reconnectExpired(backgroundedAt)) lock()
    }

    fun lock() {
        if (enabled && !locked) {
            feedback = null
            locked = true
            authorizationChanged()
        }
    }

    fun verify(turnOff: Boolean = false) {
        if (authenticating) return
        val manager = activity.getSystemService(BiometricManager::class.java)
        when (manager?.canAuthenticate(authenticators)) {
            BiometricManager.BIOMETRIC_SUCCESS -> Unit
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> {
                feedback = "Set a screen lock in Android Settings, then try again."
                return
            }
            else -> {
                feedback = "Device verification is unavailable. Try again."
                return
            }
        }

        feedback = null
        authenticating = true
        val signal = CancellationSignal()
        request = signal
        val prompt = BiometricPrompt.Builder(activity)
            .setTitle(if (locked) "Verify to reconnect" else "Enable reconnect verification")
            .setAllowedAuthenticators(authenticators)
            .build()
        prompt.authenticate(signal, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                if (request !== signal) return
                request = null
                authenticating = false
                preferences.edit().putBoolean("reconnect_opt_out", turnOff).apply()
                enabled = !turnOff
                locked = false
                authorizationChanged()
            }

            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                if (request !== signal) return
                request = null
                authenticating = false
                feedback = errString.toString()
            }
        })
    }

    fun cancelVerification() {
        val pending = request
        request = null
        pending?.cancel()
        authenticating = false
    }
}

@Composable
fun DeviceLockScreen(deviceLock: DeviceLock) {
    var optOut by rememberSaveable { mutableStateOf(false) }
    Surface(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier.fillMaxSize().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
        ) {
            Text("Verify to reconnect", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
            Text("Use your device’s screen lock to continue.", textAlign = TextAlign.Center)
            Button(onClick = { deviceLock.verify() }, enabled = !deviceLock.authenticating) {
                Text("Verify device")
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(
                    checked = optOut,
                    onCheckedChange = { optOut = it },
                    enabled = !deviceLock.authenticating,
                    colors = CheckboxDefaults.colors(checkedColor = MaterialTheme.colorScheme.error),
                )
                Text(
                    "I don’t want to be bothered, I don’t care about security",
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall,
                )
            }
            if (optOut) {
                OutlinedButton(onClick = { deviceLock.verify(turnOff = true) }, enabled = !deviceLock.authenticating) {
                    Text("Verify and turn off future checks")
                }
            }
            deviceLock.feedback?.let { Text(it, textAlign = TextAlign.Center) }
        }
    }
}
