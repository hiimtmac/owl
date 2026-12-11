package org.owl.app

import android.app.Activity
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import org.json.JSONObject

private const val markReadAction = "org.owl.app.action.MARK_READ"
private const val copySSHAction = "org.owl.app.action.COPY_SSH"
private const val sshCommandExtra = "owl.sshCommand"

// The actions on an alert, matching iOS: Mark as read always, Open link and Copy SSH command when
// the push carries them. Every alert was saved to the inbox before it was shown, so marking it
// read only dismisses it.
internal fun Context.alertActions(item: InboxItem, uri: Uri): List<Notification.Action> {
    val metadata = JSONObject(item.payload).getJSONObject("owl")
    val actions = mutableListOf(action("Mark as read", broadcast(markReadAction, item, uri)))
    metadata.optString("url").let(Uri::parse).takeIf { it.scheme in listOf("http", "https") && !it.host.isNullOrEmpty() }
        ?.let { link ->
            val open = PendingIntent.getActivity(this, 0, Intent(Intent.ACTION_VIEW, link), PendingIntent.FLAG_IMMUTABLE)
            actions += action("Open link", open)
        }
    metadata.optJSONObject("ssh")?.let { ssh ->
        actions += action("Copy SSH command", broadcast(copySSHAction, item, uri) { putExtra(sshCommandExtra, sshCommand(ssh)) })
    }
    return actions
}

private fun action(title: String, intent: PendingIntent) = Notification.Action.Builder(null, title, intent).build()

// The notification's URI keeps each alert's intents distinct, since extras do not.
private fun Context.broadcast(action: String, item: InboxItem, uri: Uri, extras: Intent.() -> Unit = {}): PendingIntent {
    val intent = Intent(this, AlertActionReceiver::class.java).setAction(action).setData(uri)
        .putExtra(selectedNotification, item.id).apply(extras)
    return PendingIntent.getBroadcast(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
}

class AlertActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(selectedNotification) ?: return
        when (intent.action) {
            markReadAction -> context.getSystemService(NotificationManager::class.java).cancel(id, 0)
            copySSHAction -> {
                val command = intent.getStringExtra(sshCommandExtra) ?: return
                context.getSystemService(ClipboardManager::class.java)
                    .setPrimaryClip(ClipData.newPlainText("SSH command", command))
                // Android 13 and later confirm the copy themselves.
                if (Build.VERSION.SDK_INT < 33) Toast.makeText(context, "SSH command copied", Toast.LENGTH_SHORT).show()
            }
        }
    }
}

// The launcher's long-press shortcut. It has no UI: it clears the alerts, and with them the
// badge, then finishes, so the app never appears.
class MarkAllReadActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        clearAlerts()
        Toast.makeText(this, "Marked all as read", Toast.LENGTH_SHORT).show()
        finish()
    }
}

// Dynamic rather than static, because the application ID is configurable and a static shortcut's
// intent must name it.
internal fun Context.publishShortcuts() {
    val intent = Intent(this, MarkAllReadActivity::class.java).setAction(Intent.ACTION_VIEW)
    val shortcut = ShortcutInfo.Builder(this, "mark-all-read")
        .setShortLabel("Mark all as read")
        .setIntent(intent)
        .build()
    getSystemService(ShortcutManager::class.java).dynamicShortcuts = listOf(shortcut)
}
