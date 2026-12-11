package org.owl.app

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.google.android.gms.tasks.Task
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.future.await
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONObject
import org.owl.app.swift.OwlJNI

// The Firebase installation ID FCM delivers to OwlMessagingService.onRegistered.
internal val pushRegistration = MutableStateFlow<String?>(null)
internal const val pushRegistrationKey = "fcm.installation"

class MainActivity : ComponentActivity() {
    private val settings by lazy { getSharedPreferences("owl", MODE_PRIVATE) }
    private val database by lazy { OwlDatabase.get(this) }
    private val inbox by lazy { database.inbox().inbox() }
    private val nodeDirectory by lazy { File(noBackupFilesDir, "node") }
    private var server by mutableStateOf("")
    private var connectionText by mutableStateOf("Disconnected")
    private var loginURL by mutableStateOf<String?>(null)
    private var accountName by mutableStateOf<String?>(null)
    private var selected by mutableStateOf<String?>(null)
    private var enabled by mutableStateOf(false)
    private var quiet by mutableStateOf(false)
    private var client: OwlClient? = null
    private var currentScope: AccountScope? = null
    private var busy by mutableStateOf(false)
    private val registration = Mutex()
    private val requests = MutableSharedFlow<Unit>(replay = 1, extraBufferCapacity = 1)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        server = settings.getString("server", null) ?: "https://${BuildConfig.OWL_SERVER_HOST}"
        enabled = settings.getBoolean("connected", false)
        quiet = settings.getBoolean(quietKey, false)
        selected = notificationID(intent)
        publishShortcuts()
        requests.tryEmit(Unit)
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                var connection: kotlinx.coroutines.Job? = null
                requests.collect {
                    connection?.cancelAndJoin()
                    if (enabled) connection = launch { connect() }
                }
            }
        }
        enableEdgeToEdge()
        setContent {
            val dark = isSystemInDarkTheme()
            MaterialTheme(colorScheme = if (dark) dynamicDarkColorScheme(this) else dynamicLightColorScheme(this)) {
                Surface(modifier = Modifier.fillMaxSize()) {
                    OwlScreen(
                        inbox = inbox,
                        selected = selected,
                        onSelect = { selected = it },
                        connectionText = connectionText,
                        accountName = accountName,
                        loginURL = loginURL,
                        enabled = enabled,
                        busy = busy,
                        server = server,
                        onServerChange = { server = it },
                        onConnect = { start() },
                        onOpenLink = { openWeb(it) },
                        onSignOut = { signOut() },
                        onTest = { test() },
                        quiet = quiet,
                        onQuietChange = { changeQuiet(it) },
                        onClearHistory = { clear() },
                    )
                }
            }
        }
    }

    // Opening the app counts as seeing the inbox, as on iOS. Every alert shown was saved first,
    // so dismissing them all loses nothing; the launcher badge follows the active alerts.
    override fun onResume() {
        super.onResume()
        clearAlerts()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        selected = notificationID(intent)
    }

    private fun notificationID(intent: Intent): String? = intent.getStringExtra(selectedNotification)

    private fun openWeb(text: String) {
        val uri = Uri.parse(text)
        if (uri.scheme !in listOf("http", "https") || uri.host.isNullOrEmpty()) return
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri))
        } catch (_: android.content.ActivityNotFoundException) {
            connectionText = "No browser is available"
        }
    }

    private fun start() {
        val url = serverURL()
        if (url == null) {
            connectionText = "Enter an HTTPS Owl server URL"
            return
        }
        server = url.toString()
        settings.edit().putString("server", server).putBoolean("connected", true).apply()
        enabled = true
        requests.tryEmit(Unit)
    }

    private fun serverURL(): HttpUrl? = server.trim().toHttpUrlOrNull()?.takeIf {
        it.isHttps && it.encodedPath == "/" && it.query == null && it.fragment == null &&
            it.username.isEmpty() && it.password.isEmpty()
    }

    private suspend fun connect() = nodeSession.withLock session@{
        val url = serverURL() ?: return@session
        var started = false
        connectionText = "Connecting…"
        loginURL = null
        try {
            OwlJNI.beginNode(nodeDirectory.absolutePath)
            started = true
            var endpoint: JSONObject? = null
            while (endpoint == null) {
                val state = JSONObject(OwlJNI.nodeStatus())
                when (state.getString("state")) {
                    "login" -> {
                        loginURL = state.getString("url")
                        connectionText = "Tailscale sign-in required"
                    }
                    "approval" -> {
                        loginURL = null
                        connectionText = "Waiting for device approval"
                    }
                    "ready" -> endpoint = state
                    "failed" -> error(nativeFailure(state))
                }
                if (endpoint == null) delay(500)
            }
            loginURL = null
            val api = OwlClient(url, endpoint)
            client = api
            val account = api.account()
            val id = account.getString("id")
            val saved = database.inbox().scope()
            val installation = saved?.takeIf { it.server == url.host && it.account == id }?.installation
                ?: UUID.randomUUID().toString()
            val scope = AccountScope(server = url.host, account = id, installation = installation)
            inboxUpdates.withLock {
                if (!enabled) return@session
                database.activate(scope)
                if (saved != scope) clearAlerts()
            }
            currentScope = scope
            accountName = account.optString("displayName").ifEmpty { id }
            if (FirebaseApp.getApps(this).isEmpty()) {
                connectionText = "Connected · Firebase setup required for push"
                kotlinx.coroutines.awaitCancellation()
            }
            coroutineScope {
                launch {
                    while (true) {
                        delay(2_000)
                        val state = JSONObject(OwlJNI.nodeStatus())
                        check(state.getString("state") == "ready") { nativeFailure(state) }
                    }
                }
                registerTokens(api, installation)
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            // The iOS app shows the failure message; do the same so problems are diagnosable.
            Log.e("Owl", "Connection failed", error)
            connectionText = "Connection failed · ${error.message ?: error.javaClass.simpleName}"
        } catch (error: LinkageError) {
            Log.e("Owl", "Native libraries unavailable", error)
            connectionText = "Connection failed · native libraries unavailable (${error.message})"
        } finally {
            // Evicting pooled TLS connections writes close_notify to the socket, which is
            // network I/O; this finally block runs on the main thread when the lifecycle stops.
            val api = client
            client = null
            if (api != null) withContext(NonCancellable + Dispatchers.IO) { api.close() }
            currentScope = null
            accountName = null
            loginURL = null
            if (started) withContext(NonCancellable) { OwlJNI.disconnectNode().await() }
        }
    }

    private suspend fun registerTokens(api: OwlClient, installation: String) {
        pushRegistration.compareAndSet(null, settings.getString(pushRegistrationKey, null))
        try {
            FirebaseMessaging.getInstance().register().resultAsync()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w("Owl", "FCM registration failed", error)
            connectionText = "Connected · push registration failed"
        }
        pushRegistration.filterNotNull().collect { token ->
            try {
                registration.withLock {
                    if (enabled) {
                        api.register(installation, token)
                        connectionText = "Connected · push registered"
                    }
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Log.w("Owl", "Server push registration failed", error)
                connectionText = "Connected · push registration failed"
            }
        }
    }

    // The native side classifies its failure into a reason code; show it so the
    // generic "Native connection ended" becomes diagnosable on device.
    private fun nativeFailure(state: JSONObject): String {
        val reason = state.optString("reason").takeIf { it.isNotEmpty() }
        return if (reason == null) "Native connection ended" else "Native connection ended ($reason)"
    }

    private fun changeQuiet(value: Boolean) {
        quiet = value
        settings.edit().putBoolean(quietKey, value).apply()
    }

    private fun test() = action {
        val scope = checkNotNull(currentScope)
        checkNotNull(client).test(scope.account)
    }

    private fun clear() {
        lifecycleScope.launch {
            inboxUpdates.withLock {
                database.inbox().clear()
                clearAlerts()
            }
        }
    }

    private fun signOut() = action {
        var remoteCleanup = true
        withContext(NonCancellable) {
            enabled = false
            settings.edit().putBoolean("connected", false).apply()
            val scope = inboxUpdates.withLock {
                val previous = database.inbox().scope()
                database.signOut()
                clearAlerts()
                previous
            }
            registration.withLock {
                // Stop token refresh before deleting the registration.
                val api = client
                if (scope != null) {
                    remoteCleanup = api != null && runCatching { api.unregister(scope.installation) }.isSuccess
                }
            }
            if (client != null && runCatching { OwlJNI.logoutNode().await() }.isFailure) remoteCleanup = false
            requests.tryEmit(Unit)
            nodeSession.withLock {
                withContext(Dispatchers.IO) { check(nodeDirectory.deleteRecursively()) { "Could not remove node identity" } }
            }
        }
        selected = null
        connectionText = if (remoteCleanup) "Disconnected" else "Signed out locally · server cleanup unavailable"
    }

    private fun action(operation: suspend () -> Unit) {
        if (busy) return
        busy = true
        lifecycleScope.launch {
            try {
                operation()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                connectionText = error.message ?: "Owl request failed"
            } finally {
                busy = false
            }
        }
    }

    companion object {
        private val nodeSession = Mutex()
    }
}

private suspend fun <T> Task<T>.resultAsync(): T = suspendCancellableCoroutine { continuation ->
    addOnCompleteListener { task ->
        when {
            task.isCanceled -> continuation.cancel()
            task.isSuccessful -> continuation.resume(task.result)
            else -> continuation.resumeWithException(task.exception ?: IllegalStateException("Firebase request failed"))
        }
    }
}
