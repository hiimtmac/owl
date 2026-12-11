package org.owl.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONException

internal val inboxUpdates = Mutex()
internal const val selectedNotification = "owl.notification"
private const val channelId = "owl_alerts"

// Quiet saves pushes to the inbox without showing them, so they also leave no badge.
internal const val quietKey = "quiet"

class OwlMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val payload = message.data["payload"] ?: return
        runBlocking(Dispatchers.IO) {
            inboxUpdates.withLock {
                val item = try {
                    OwlDatabase.get(this@OwlMessagingService).receive(payload)
                } catch (_: JSONException) {
                    null
                }
                val quiet = getSharedPreferences("owl", MODE_PRIVATE).getBoolean(quietKey, false)
                if (item != null && !quiet) show(item)
            }
        }
    }

    override fun onRegistered(installationId: String) {
        // The foreground connection forwards it to the Owl server.
        getSharedPreferences("owl", MODE_PRIVATE).edit().putString(pushRegistrationKey, installationId).apply()
        pushRegistration.value = installationId
    }

    @SuppressLint("MissingPermission")
    private fun show(item: InboxItem) {
        val alert = item.alert()
        val title = alert.optString("title")
        val body = alert.optString("body")
        if (title.isEmpty() && body.isEmpty()) return
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(channelId, "Owl alerts", NotificationManager.IMPORTANCE_HIGH))
        val uri = Uri.Builder().scheme("owl").authority("notification")
            .appendPath(item.server).appendPath(item.account).appendPath(item.id).build()
        val intent = Intent(this, MainActivity::class.java).apply {
            data = uri
            putExtra(selectedNotification, item.id)
        }
        val open = PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        manager.notify(
            item.id, 0,
            Notification.Builder(this, channelId)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title.ifEmpty { "Owl" })
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setContentIntent(open)
                .setActions(*alertActions(item, uri).toTypedArray())
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setAutoCancel(true)
                .build(),
        )
    }
}

internal fun Context.clearAlerts() = getSystemService(NotificationManager::class.java).cancelAll()
