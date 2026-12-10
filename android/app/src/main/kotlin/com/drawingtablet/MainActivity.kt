package com.drawingtablet

import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.drawingtablet.network.ConnectionState
import com.drawingtablet.network.ServerAddress
import com.drawingtablet.network.ServiceDiscovery
import com.drawingtablet.network.NetworkClient
import com.drawingtablet.ui.ConnectionScreen
import com.drawingtablet.ui.StreamScreen
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private var client: NetworkClient? = null
    private lateinit var serviceDiscovery: ServiceDiscovery

    override fun onCreate(savedInstanceState: Bundle?) {
        // Switch from splash theme to regular theme
        setTheme(R.style.Theme_DrawingTablet)
        super.onCreate(savedInstanceState)
        
        serviceDiscovery = ServiceDiscovery(this)
        serviceDiscovery.start()

        // Keep screen on
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // Hide system bars for immersive mode
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).let { controller ->
            controller.hide(WindowInsetsCompat.Type.systemBars())
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }

        setContent {
            MaterialTheme {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background,
                ) {
                    DrawingTabletApp()
                }
            }
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        serviceDiscovery.stop()
        client?.close()
    }

    @Composable
    fun DrawingTabletApp() {
        var currentClient by remember { mutableStateOf<NetworkClient?>(null) }
        val connectionState by currentClient?.connectionState?.collectAsState()
            ?: remember { mutableStateOf(ConnectionState.Disconnected) }
        val discoveredServers by serviceDiscovery.servers.collectAsState()
        val scope = rememberCoroutineScope()
        
        val context = androidx.compose.ui.platform.LocalContext.current
        val prefs = remember { PreferencesManager(context) }
        
        var lastError by remember { mutableStateOf<String?>(null) }
        var fingerDrawing by remember { mutableStateOf(prefs.fingerDrawing) }

        // Safety: Track rapid disconnects to prevent loops
        var disconnectCount by remember { mutableIntStateOf(0) }

        fun connectTo(address: String, port: Int) {
            // Close existing client if any
            currentClient?.close()
            lastError = null

            // Create new client and connect
            val newClient = NetworkClient(address, port)
            currentClient = newClient
            client = newClient

            scope.launch {
                newClient.connect()
            }
        }

        // Auto-connect logic (Triggers on app start or recovery)
        LaunchedEffect(discoveredServers, currentClient) {
            // Only auto-connect if no client exists AND auto-connect is enabled
            if (currentClient == null && prefs.shouldAutoConnect) {
                val savedHost = prefs.rememberedServerHost
                val savedPort = prefs.rememberedServerPort
                if (savedHost != null) {
                    val found = discoveredServers.find { it.host == savedHost && it.port == savedPort }
                    if (found != null || prefs.rememberedServerIsManual) {
                        connectTo(savedHost, savedPort)
                    }
                }
            }
        }
        
        // Connection Monitoring: Reset count on stable connection, Disable auto-connect on loops
        LaunchedEffect(connectionState) {
            when (connectionState) {
                is ConnectionState.Connected -> {
                    // If we stay connected for 5 seconds, reset the error count
                    kotlinx.coroutines.delay(5000)
                    disconnectCount = 0
                }
                is ConnectionState.Disconnected, is ConnectionState.Error -> {
                    // If we were trying to connect (client exists) and failed
                    if (currentClient != null) {
                        disconnectCount++
                        
                        if (disconnectCount >= 3) {
                            prefs.shouldAutoConnect = false
                            disconnectCount = 0
                            android.widget.Toast.makeText(
                                context, 
                                "Auto-connect disabled due to unstable connection", 
                                android.widget.Toast.LENGTH_LONG
                            ).show()
                        }
                        
                        // Reset client to allow retry (if not disabled)
                        // This enables the "Auto-reconnect" behavior
                        lastError = (connectionState as? ConnectionState.Error)?.message
                        val failedClient = currentClient
                        currentClient = null
                        failedClient?.close()
                    }
                }
                else -> {}
            }
        }

        when (val state = connectionState) {
            is ConnectionState.Disconnected, is ConnectionState.Connecting, is ConnectionState.Error -> {
                ConnectionScreen(
                    connectionState = connectionState,
                    errorMessage = lastError,
                    discoveredServers = discoveredServers,
                    initialAddress = prefs.lastManualAddress,
                    onConnect = { address, port, remember, manual ->
                        if (manual) {
                            prefs.lastManualAddress = ServerAddress(address, port).toString()
                        }
                        if (remember) {
                            prefs.rememberedServerHost = address
                            prefs.rememberedServerPort = port
                            prefs.rememberedServerIsManual = manual
                            prefs.shouldAutoConnect = true
                        } else {
                            // If manual connection without remember, disable auto-connect for future
                            prefs.shouldAutoConnect = false
                        }
                        connectTo(address, port)
                    }
                )
            }
            is ConnectionState.Connected -> {
                currentClient?.let { client ->
                    StreamScreen(
                        client = client,
                        videoPackets = client.videoPackets,
                        width = state.width,
                        height = state.height,
                        fingerDrawing = fingerDrawing,
                        onFingerDrawingChange = { enabled ->
                            fingerDrawing = enabled
                            prefs.fingerDrawing = enabled
                        },
                        onDisconnect = {
                            client.disconnect()
                            currentClient = null
                        }
                    )
                }
            }
        }
    }
}
