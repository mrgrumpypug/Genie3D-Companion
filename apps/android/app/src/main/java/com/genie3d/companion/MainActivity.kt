package com.genie3d.companion

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import com.genie3d.companion.network.NetworkService
import com.genie3d.companion.network.RemotePairingClient
import com.genie3d.companion.storage.KeystoreHelper
import com.genie3d.companion.ui.GenieCompanionApp
import com.genie3d.companion.ui.theme.Genie3DTheme

class MainActivity : ComponentActivity() {
    private val requestCameraPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { isGranted: Boolean ->
        // Camera permission result
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        RemotePairingClient.initialize(this)

        // Initialize saved desktop if present
        val keystoreHelper = KeystoreHelper(this)
        NetworkService.shared.configurePersistence(keystoreHelper)
        keystoreHelper.loadDesktop()?.let { desktop ->
            NetworkService.shared.setDesktop(desktop)
        }

        checkCameraPermission()

        setContent {
            Genie3DTheme {
                GenieCompanionApp(
                    onStartCapture = {
                        checkCameraPermission()
                    }
                )
            }
        }
    }

    private fun checkCameraPermission() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestCameraPermissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }
}
