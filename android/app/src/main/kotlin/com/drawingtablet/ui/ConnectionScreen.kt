package com.drawingtablet.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.drawingtablet.R
import com.drawingtablet.network.ConnectionState
import com.drawingtablet.network.DEFAULT_SERVER_PORT
import com.drawingtablet.network.DiscoveredServer
import com.drawingtablet.network.ServerAddress

@Composable
fun ConnectionScreen(
    connectionState: ConnectionState,
    errorMessage: String?,
    discoveredServers: List<DiscoveredServer>,
    initialAddress: String,
    onConnect: (address: String, port: Int, remember: Boolean, manual: Boolean) -> Unit,
    modifier: Modifier = Modifier
) {
    val isConnecting = connectionState is ConnectionState.Connecting
    var rememberServer by remember { mutableStateOf(false) }
    var addressText by rememberSaveable { mutableStateOf(initialAddress) }
    val manualAddress = ServerAddress.parse(addressText)

    fun connectManually() {
        if (isConnecting) return
        manualAddress?.let { onConnect(it.host, it.port, rememberServer, true) }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(
                brush = Brush.verticalGradient(
                    colors = listOf(
                        Color(0xFF1A2E24), // Dark teal/black
                        Color(0xFF163E2E)  // Deep teal
                    )
                )
            )
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            // ── Header ─────────────────────────────────────────────────
            Image(
                painter = painterResource(id = R.mipmap.ic_launcher),
                contentDescription = "Drawing Tablet",
                modifier = Modifier
                    .size(120.dp)
                    .clip(RoundedCornerShape(24.dp))
            )
            Spacer(modifier = Modifier.height(16.dp))
            Text(
                text = "Drawing Tablet",
                style = MaterialTheme.typography.headlineLarge,
                color = Color.White
            )

            Spacer(modifier = Modifier.height(48.dp))

            // ── Discovery / List ───────────────────────────────────────
            if (discoveredServers.isEmpty()) {
                CircularProgressIndicator(
                    color = Color(0xFF5BA88C),
                    modifier = Modifier.size(48.dp)
                )
                Spacer(modifier = Modifier.height(24.dp))
                Text(
                    text = "Looking for drawing tablet server...",
                    style = MaterialTheme.typography.titleMedium,
                    color = Color.White
                )
                Spacer(modifier = Modifier.height(8.dp))
                Text(
                    text = "Please start the server on your computer",
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.LightGray
                )
            } else {
                Text(
                    text = "Available Servers",
                    style = MaterialTheme.typography.titleMedium,
                    color = Color.LightGray,
                    modifier = Modifier.align(Alignment.Start)
                )
                Spacer(modifier = Modifier.height(16.dp))
                
                Column(
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    for (server in discoveredServers) {
                        ServerCard(
                            server = server,
                            enabled = !isConnecting,
                            onClick = { onConnect(server.host, server.port, rememberServer, false) }
                        )
                    }
                }
            }

            Spacer(modifier = Modifier.height(24.dp))

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                OutlinedTextField(
                    value = addressText,
                    onValueChange = { addressText = it },
                    label = { Text("Server address") },
                    placeholder = { Text("192.168.1.10:$DEFAULT_SERVER_PORT") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Uri,
                        imeAction = ImeAction.Go
                    ),
                    keyboardActions = KeyboardActions(onGo = { connectManually() }),
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedTextColor = Color.White,
                        unfocusedTextColor = Color.White,
                        cursorColor = Color.White,
                        focusedLabelColor = Color.LightGray,
                        unfocusedLabelColor = Color.LightGray,
                        focusedPlaceholderColor = Color.Gray,
                        unfocusedPlaceholderColor = Color.Gray,
                        focusedBorderColor = Color(0xFF5BA88C),
                        unfocusedBorderColor = Color.Gray
                    )
                )
                Button(
                    onClick = { connectManually() },
                    enabled = !isConnecting && manualAddress != null
                ) {
                    Text("Connect")
                }
            }

            Spacer(modifier = Modifier.height(16.dp))

            // Remember Checkbox
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { rememberServer = !rememberServer },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center
            ) {
                Checkbox(
                    checked = rememberServer,
                    onCheckedChange = { rememberServer = it },
                    colors = CheckboxDefaults.colors(
                        checkedColor = Color(0xFF5BA88C),
                        uncheckedColor = Color.Gray,
                        checkmarkColor = Color.White
                    )
                )
                Spacer(modifier = Modifier.width(8.dp))
                Text(
                    text = "Remember this server (Auto-connect)",
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.LightGray
                )
            }

            // ── Error Message ──────────────────────────────────────────
            if (errorMessage != null) {
                Spacer(modifier = Modifier.height(24.dp))
                Card(
                    colors = CardDefaults.cardColors(
                        containerColor = MaterialTheme.colorScheme.errorContainer
                    )
                ) {
                    Text(
                        text = errorMessage,
                        color = MaterialTheme.colorScheme.onErrorContainer,
                        modifier = Modifier.padding(16.dp)
                    )
                }
            }
        }
    }
}

/** A single discovered-server card with host:port. */
@Composable
private fun ServerCard(
    server: DiscoveredServer,
    enabled: Boolean,
    onClick: () -> Unit
) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick),
        colors = CardDefaults.cardColors(
            containerColor = Color(0xFF0F4634) // Teal card
        )
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Column {
                Text(
                    text = server.name,
                    style = MaterialTheme.typography.titleMedium,
                    color = Color.White
                )
                Text(
                    text = "${server.host}:${server.port}",
                    style = MaterialTheme.typography.bodySmall,
                    color = Color.Gray
                )
            }

            Icon(
                imageVector = Icons.AutoMirrored.Filled.ArrowForward,
                contentDescription = "Connect",
                tint = Color(0xFF5BA88C)
            )
        }
    }
}
