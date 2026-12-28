package org.owl.app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.Email
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.flow.Flow

/// The two-tab root, mirroring the iOS RootView: Inbox and Account, with the notification
/// detail pushed over everything when one is selected.
@Composable
internal fun OwlScreen(
    inbox: Flow<List<InboxItem>>,
    selected: String?,
    onSelect: (String?) -> Unit,
    connectionText: String,
    accountName: String?,
    loginURL: String?,
    enabled: Boolean,
    busy: Boolean,
    server: String,
    onServerChange: (String) -> Unit,
    onConnect: () -> Unit,
    onOpenLink: (String) -> Unit,
    onSignOut: () -> Unit,
    onTest: () -> Unit,
    onClearHistory: () -> Unit,
    quiet: Boolean,
    onQuietChange: (Boolean) -> Unit,
) {
    val history by inbox.collectAsStateWithLifecycle(initialValue = emptyList())
    val selectedIndex = history.indexOfFirst { it.id == selected }
    val selectedItem = history.getOrNull(selectedIndex)
    BackHandler(enabled = selectedItem != null) { onSelect(null) }
    val context = LocalContext.current
    var canNotify by remember {
        mutableStateOf(Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { canNotify = it }
    if (selectedItem != null) {
        // Keyed so moving to the previous or next notification starts at the top.
        key(selectedItem.id) {
            Column(
                modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)
                    .padding(16.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                NotificationDetail(
                    selectedItem,
                    previous = history.getOrNull(selectedIndex - 1)?.id,
                    next = history.getOrNull(selectedIndex + 1)?.id,
                    onSelect = onSelect,
                    onBack = { onSelect(null) },
                    onOpenLink = onOpenLink,
                )
            }
        }
        return
    }
    var tab by rememberSaveable { mutableStateOf(0) }
    Scaffold(
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = tab == 0, onClick = { tab = 0 },
                    icon = { Icon(Icons.Filled.Email, contentDescription = null) },
                    label = { Text("Inbox") },
                )
                NavigationBarItem(
                    selected = tab == 1, onClick = { tab = 1 },
                    icon = { Icon(Icons.Filled.AccountCircle, contentDescription = null) },
                    label = { Text("Account") },
                )
            }
        },
    ) { inner ->
        if (tab == 0) {
            InboxTab(
                padding = inner,
                inbox = history,
                connectionText = connectionText,
                loginURL = loginURL,
                accountName = accountName,
                onSignIn = onOpenLink,
                onSelect = onSelect,
                onClear = onClearHistory,
            )
        } else {
            AccountTab(
                padding = inner,
                connectionText = connectionText,
                accountName = accountName,
                loginURL = loginURL,
                enabled = enabled,
                busy = busy,
                server = server,
                onServerChange = onServerChange,
                onConnect = onConnect,
                onSignIn = onOpenLink,
                onSignOut = onSignOut,
                onTest = onTest,
                canNotify = canNotify,
                onRequestPermission = { permission.launch(Manifest.permission.POST_NOTIFICATIONS) },
                quiet = quiet,
                onQuietChange = onQuietChange,
            )
        }
    }
}

@Composable
internal fun TopBar(title: String, connectionText: String, actions: @Composable RowScope.() -> Unit = {}) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.weight(1f))
        actions()
        ConnectionDot(connectionText)
    }
}

/// The toolbar dot from the iOS app: color shows the connection state, tap for the details.
@Composable
internal fun ConnectionDot(connectionText: String) {
    var details by remember { mutableStateOf(false) }
    Box(
        Modifier.size(14.dp).clip(CircleShape).background(dotColor(connectionText))
            .clickable { details = true },
    )
    if (details) {
        AlertDialog(
            onDismissRequest = { details = false },
            title = { Text("Connection") },
            text = { Text(connectionText) },
            confirmButton = { TextButton(onClick = { details = false }) { Text("OK") } },
        )
    }
}

/// Dot colors match the iOS ConnectionState: green connected, orange needs action, red failed.
internal fun dotColor(text: String): Color = when {
    text.startsWith("Connection failed") -> Color(0xFFE53935)
    text.startsWith("Connected") && !text.contains("failed") && !text.contains("required") -> Color(0xFF34C759)
    text.startsWith("Connected") || text.contains("sign-in") || text.contains("approval") -> Color(0xFFFF9F0A)
    else -> Color(0xFF8E8E93)
}
