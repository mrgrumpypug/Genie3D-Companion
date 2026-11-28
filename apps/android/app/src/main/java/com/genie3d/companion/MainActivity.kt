package com.genie3d.companion

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import com.genie3d.companion.core.network.NetworkService
import com.genie3d.companion.core.network.RemotePairingClient
import com.genie3d.companion.core.storage.KeystoreHelper
import com.genie3d.companion.ui.GenieCompanionApp
import com.genie3d.companion.ui.theme.Genie3DTheme

class MainActivity : ComponentActivity() {
    private val requestCameraPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { _: Boolean ->
        // Camera permission result handled by CaptureScreen / SettingsScreen state
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        RemotePairingClient.initialize(this)

        val keystoreHelper = KeystoreHelper(this)
        NetworkService.shared.configurePersistence(keystoreHelper)
        NetworkService.shared.registerNetworkMonitor(this)
        keystoreHelper.loadDesktop()?.let { desktop ->
            NetworkService.shared.setDesktop(desktop)
        }

        checkCameraPermission()

        setContent {
            Genie3DTheme {
                GenieCompanionApp(
                    keystoreHelper = keystoreHelper,
                    onStartCapture = { checkCameraPermission() },
                )
            }
        }
    }

    override fun onDestroy() {
        NetworkService.shared.unregisterNetworkMonitor()
        super.onDestroy()
    }

    private fun checkCameraPermission() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestCameraPermissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }
}
