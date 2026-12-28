package org.owl.app

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import java.time.Instant
import org.json.JSONObject

@Composable
internal fun NotificationDetail(
    item: InboxItem,
    previous: String?,
    next: String?,
    onSelect: (String) -> Unit,
    onBack: () -> Unit,
    onOpenLink: (String) -> Unit,
) {
    val context = LocalContext.current
    val payload = JSONObject(item.payload)
    val metadata = payload.getJSONObject("owl")
    val alert = item.alert()
    // Previous and next follow the inbox order, newest first, like Mail's arrows.
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Button(onClick = onBack) { Text("Back to inbox") }
        Spacer(Modifier.weight(1f))
        IconButton(onClick = { previous?.let(onSelect) }, enabled = previous != null) {
            Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "Newer notification")
        }
        IconButton(onClick = { next?.let(onSelect) }, enabled = next != null) {
            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Older notification")
        }
    }
    Text(alert.optString("title").ifEmpty { "Owl notification" }, style = MaterialTheme.typography.headlineSmall)
    alert.optString("subtitle").takeIf { it.isNotEmpty() }?.let { Text(it) }
    alert.optString("body").takeIf { it.isNotEmpty() }?.let { Text(it) }
    metadata.optJSONObject("origin")?.let { origin ->
        listOf("machine", "project", "agent", "session").forEach { field ->
            origin.optString(field).takeIf { it.isNotEmpty() }?.let { Text("$field · $it") }
        }
    }
    Text("Sent ${metadata.optString("sentAt")}")
    Text("Received ${Instant.ofEpochMilli(item.receivedAt)}")
    metadata.optString("url").takeIf { it.isNotEmpty() }?.let { url ->
        Button(onClick = { onOpenLink(url) }) { Text("Open link") }
    }
    metadata.optJSONObject("ssh")?.let { ssh ->
        Button(onClick = {
            context.getSystemService(ClipboardManager::class.java)
                .setPrimaryClip(ClipData.newPlainText("SSH command", sshCommand(ssh)))
        }) { Text("Copy SSH command") }
    }
}

internal fun sshCommand(ssh: JSONObject): String {
    fun quote(value: String) = "'" + value.replace("'", "'\\''") + "'"
    val host = ssh.optString("host")
    val user = ssh.optString("user")
    val destination = if (user.isEmpty()) host else "$user@$host"
    val port = ssh.optInt("port", 22)
    val tmux = ssh.optString("tmuxSession")
    val remote = if (tmux.isEmpty()) "" else " " + quote("tmux new-session -A -s ${quote(tmux)}")
    return "ssh -p $port -- ${quote(destination)}$remote"
}
