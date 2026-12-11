package org.owl.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

// Connection, notifications, server and sign-out, mirroring the iOS AccountView sections.
@Composable
internal fun AccountTab(
    padding: PaddingValues,
    connectionText: String,
    accountName: String?,
    loginURL: String?,
    enabled: Boolean,
    busy: Boolean,
    server: String,
    onServerChange: (String) -> Unit,
    onConnect: () -> Unit,
    onSignIn: (String) -> Unit,
    onSignOut: () -> Unit,
    onTest: () -> Unit,
    canNotify: Boolean,
    onRequestPermission: () -> Unit,
    quiet: Boolean,
    onQuietChange: (Boolean) -> Unit,
) {
    var confirmingSignOut by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().padding(padding)) {
        TopBar("Account", connectionText)
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Section("Connection") {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.size(10.dp).clip(CircleShape).background(dotColor(connectionText)))
                    Text(connectionText)
                }
                accountName?.let { LabeledRow("Signed in as", it) }
                loginURL?.let { SignInPrompt(it, onSignIn) }
            }
            Section(
                "Notifications",
                footer = "Quiet saves notifications to the inbox without showing them. `owl mute` on a machine stops it sending instead.",
            ) {
                if (canNotify) {
                    LabeledRow("Permission", "Allowed")
                } else {
                    Button(onClick = onRequestPermission) { Text("Allow notifications") }
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("Quiet", modifier = Modifier.weight(1f))
                    Switch(checked = quiet, onCheckedChange = onQuietChange)
                }
                Button(onClick = onTest, enabled = accountName != null && !busy) {
                    Text("Send test notification")
                }
            }
            Section("Server", footer = "Changing servers changes where this phone registers, and deletes its notification history.") {
                OutlinedTextField(
                    value = server, onValueChange = onServerChange,
                    enabled = !enabled, label = { Text("Server URL") }, singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                )
                if (!enabled || connectionText.startsWith("Connection failed") ||
                    connectionText.endsWith("registration failed")
                ) {
                    Button(onClick = onConnect, enabled = !busy) { Text(if (enabled) "Reconnect" else "Connect") }
                }
            }
            if (enabled) {
                Section("Sign out", footer = "Unregisters only this phone, removes it from the Owl tailnet and deletes its notification history.") {
                    TextButton(
                        onClick = { confirmingSignOut = true },
                        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                    ) { Text("Sign out") }
                }
            }
        }
    }
    if (confirmingSignOut) {
        AlertDialog(
            onDismissRequest = { confirmingSignOut = false },
            title = { Text("Sign out of Owl?") },
            confirmButton = {
                TextButton(onClick = { confirmingSignOut = false; onSignOut() }) { Text("Sign out") }
            },
            dismissButton = { TextButton(onClick = { confirmingSignOut = false }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun Section(title: String, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
        if (footer != null) {
            Text(footer, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        HorizontalDivider()
    }
}

@Composable
private fun LabeledRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(label, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, modifier = Modifier.weight(1f), textAlign = TextAlign.End)
    }
}
