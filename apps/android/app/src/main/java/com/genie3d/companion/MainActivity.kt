package com.genie3d.companion

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import com.genie3d.companion.core.network.NetworkService
import com.genie3d.companion.core.network.RemotePairingClient
import com.genie3d.companion.core.storage.KeystoreHelper
import com.genie3d.companion.ui.DeviceLock
import com.genie3d.companion.ui.DeviceLockScreen
import com.genie3d.companion.ui.GenieCompanionApp
import com.genie3d.companion.ui.theme.Genie3DTheme

class MainActivity : ComponentActivity() {
    private lateinit var deviceLock: DeviceLock
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        RemotePairingClient.initialize(this)
        val network = NetworkService.shared
        val keystoreHelper = KeystoreHelper(this)
        val desktop = keystoreHelper.loadDesktop()
        deviceLock = DeviceLock(this, desktop != null, ::applyConnectionAuthorization)
        network.authorizeDesktopConnection(!deviceLock.locked, deviceLock.enabled)
        network.configurePersistence(keystoreHelper)
        network.registerNetworkMonitor(this)
        desktop?.let { network.setDesktop(it) }
        lifecycleScope.launch {
            network.needsReconnectVerification.collect { required ->
                if (required) deviceLock.lock()
            }
        }

        setContent {
            Genie3DTheme {
                val shellState = rememberSaveableStateHolder()
                if (deviceLock.locked) {
                    DeviceLockScreen(deviceLock)
                } else {
                    shellState.SaveableStateProvider("companion-shell") {
                        GenieCompanionApp(
                            keystoreHelper = keystoreHelper,
                            deviceLock = deviceLock,
                        )
                    }
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        deviceLock.foreground(NetworkService.shared.currentDesktop.value != null)
        applyConnectionAuthorization()
    }

    override fun onStop() {
        deviceLock.background()
        NetworkService.shared.markBackgrounded()
        super.onStop()
    }

    override fun onDestroy() {
        deviceLock.cancelVerification()
        NetworkService.shared.unregisterNetworkMonitor()
        super.onDestroy()
    }

    private fun applyConnectionAuthorization() {
        val network = NetworkService.shared
        network.authorizeDesktopConnection(!deviceLock.locked, deviceLock.enabled)
        if (!deviceLock.locked && !network.connectionState.value.isConnected) network.startConnection()
    }
}
