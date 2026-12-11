package org.owl.app

import java.io.Closeable
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Proxy
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Credentials
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONObject

internal class OwlClient(private val server: HttpUrl, endpoint: JSONObject) : Closeable {
    private val credentials = Credentials.basic(endpoint.getString("username"), endpoint.getString("password"))
    private val client = OkHttpClient.Builder()
        .proxy(Proxy(Proxy.Type.HTTP, InetSocketAddress(endpoint.getString("host"), endpoint.getInt("port"))))
        .proxyAuthenticator { _, response ->
            if (response.request.header("Proxy-Authorization") != null) null
            else response.request.newBuilder().header(
                "Proxy-Authorization",
                credentials,
            ).build()
        }
        .followRedirects(false)
        .followSslRedirects(false)
        .callTimeout(20, TimeUnit.SECONDS)
        .build()

    suspend fun account(): JSONObject = JSONObject(request("GET", "me"))

    suspend fun register(id: String, token: String) {
        request(
            "PUT", "installations/$id",
            JSONObject().put("provider", "fcm").put("token", token).put("name", android.os.Build.MODEL),
        )
    }

    suspend fun unregister(id: String) {
        request("DELETE", "installations/$id", allowMissing = true)
    }

    suspend fun test(account: String) {
        val id = UUID.randomUUID().toString()
        val meta = JSONObject().put("v", 1).put("id", id).put("account", account)
            .put("server", server.host).put("sentAt", Instant.now().toString())
        val aps = JSONObject().put("alert", JSONObject().put("title", "Owl").put("body", "Test notification"))
            .put("mutable-content", 1)
        request(
            "POST", "notifications", JSONObject().put("requestID", id).put("priority", 10)
                .put("payload", JSONObject().put("aps", aps).put("owl", meta)),
        )
    }

    private suspend fun request(
        method: String, path: String, json: JSONObject? = null, allowMissing: Boolean = false,
    ): String = suspendCancellableCoroutine { continuation ->
        val url = server.newBuilder().addPathSegments(path).build()
        val body = json?.toString()?.toRequestBody("application/json".toMediaType())
        val call = client.newCall(Request.Builder().url(url).method(method, body).build())
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

            override fun onResponse(call: Call, response: Response) {
                try {
                    val text = response.use {
                        if (!it.isSuccessful && !(allowMissing && it.code == 404)) {
                            throw IOException("Owl server returned HTTP ${it.code}")
                        }
                        it.body.string()
                    }
                    continuation.resume(text)
                } catch (e: IOException) {
                    continuation.resumeWithException(e)
                }
            }
        })
    }

    override fun close() {
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
    }
}
