package org.owl.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import org.json.JSONObject

// This device's history, read from local storage. It needs no connection to Owl.
@Composable
internal fun InboxTab(
    padding: PaddingValues,
    inbox: List<InboxItem>,
    connectionText: String,
    loginURL: String?,
    accountName: String?,
    onSignIn: (String) -> Unit,
    onSelect: (String) -> Unit,
    onClear: () -> Unit,
) {
    var confirmingClear by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().padding(padding)) {
        TopBar("Owl", connectionText) {
            if (inbox.isNotEmpty()) {
                TextButton(onClick = { confirmingClear = true }) { Text("Clear") }
            }
        }
        if (confirmingClear) {
            AlertDialog(
                onDismissRequest = { confirmingClear = false },
                title = { Text("Delete this phone's notification history?") },
                confirmButton = {
                    TextButton(onClick = { confirmingClear = false; onClear() }) { Text("Clear history") }
                },
                dismissButton = { TextButton(onClick = { confirmingClear = false }) { Text("Cancel") } },
            )
        }
        LazyColumn(modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 16.dp)) {
            loginURL?.let { url -> item { SignInPrompt(url, onSignIn) } }
            if (inbox.isEmpty()) item { EmptyInbox(accountName) }
            items(inbox, key = { it.id }) { entry ->
                NotificationRow(entry, onSelect)
                HorizontalDivider()
            }
            if (inbox.isNotEmpty()) {
                item {
                    Text(
                        "Saved only on this phone. Notifications this phone did not receive are missing.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(vertical = 12.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun EmptyInbox(accountName: String?) {
    Column(
        Modifier.fillMaxWidth().padding(vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text("No notifications", style = MaterialTheme.typography.titleLarge)
        Text(
            if (accountName == null) "Sign in to start saving notifications on this phone."
            else "Run `owl notify` on a machine, or send a test from Account.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun NotificationRow(entry: InboxItem, onSelect: (String) -> Unit) {
    val alert = entry.alert()
    val origin = runCatching { JSONObject(entry.payload).optJSONObject("owl")?.optJSONObject("origin") }.getOrNull()
    val meta = listOf(
        origin?.optString("agent"), origin?.optString("project"), origin?.optString("machine"),
    ).filterNotNull().filter { it.isNotEmpty() }.joinToString(" · ")
    Column(
        Modifier.fillMaxWidth().clickable { onSelect(entry.id) }.padding(vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                alert.optString("title").ifEmpty { "Owl notification" },
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.weight(1f),
            )
            Text(
                receivedTime(entry.receivedAt),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        alert.optString("subtitle").takeIf { it.isNotEmpty() }
            ?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
        alert.optString("body").takeIf { it.isNotEmpty() }?.let {
            Text(it, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (meta.isNotEmpty()) {
            Text(meta, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

private val timeFormat: DateTimeFormatter = DateTimeFormatter.ofPattern("MMM d, HH:mm")

private fun receivedTime(millis: Long): String =
    Instant.ofEpochMilli(millis).atZone(ZoneId.systemDefault()).format(timeFormat)
