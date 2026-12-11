package com.genie3d.companion.ui

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

class DeviceLock(private val activity: Activity) {
    private val preferences = activity.getSharedPreferences("companion_device_lock", Context.MODE_PRIVATE)
    private val authenticators = BiometricManager.Authenticators.BIOMETRIC_STRONG or
        BiometricManager.Authenticators.DEVICE_CREDENTIAL
    private var request: CancellationSignal? = null

    var enabled by mutableStateOf(preferences.getBoolean("enabled", false))
        private set
    var locked by mutableStateOf(enabled)
        private set
    var authenticating by mutableStateOf(false)
        private set
    var feedback by mutableStateOf<String?>(null)
        private set

    fun lock() {
        if (enabled) {
            feedback = null
            locked = true
        }
    }

    fun turnOff() {
        if (locked) return
        preferences.edit().putBoolean("enabled", false).apply()
        enabled = false
        feedback = null
    }

    fun verify() {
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
            .setTitle(if (locked) "Unlock Genie3D Companion" else "Set up Companion device lock")
            .setAllowedAuthenticators(authenticators)
            .build()
        prompt.authenticate(signal, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                if (request !== signal) return
                request = null
                authenticating = false
                if (!enabled) {
                    preferences.edit().putBoolean("enabled", true).apply()
                    enabled = true
                }
                locked = false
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
    Surface(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier.fillMaxSize().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
        ) {
            Text("Companion is locked", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
            Text("Use your device’s screen lock to continue.", textAlign = TextAlign.Center)
            Button(onClick = deviceLock::verify, enabled = !deviceLock.authenticating) {
                Text("Unlock Companion")
            }
            deviceLock.feedback?.let { Text(it, textAlign = TextAlign.Center) }
        }
    }
}
