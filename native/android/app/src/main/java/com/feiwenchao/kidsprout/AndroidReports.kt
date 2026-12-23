package com.feiwenchao.kidsprout

import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.os.Build
import androidx.core.content.edit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.net.CookieHandler
import java.net.URL
import javax.net.ssl.HttpsURLConnection
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

class SproutApplication : Application() {
    internal val reports by lazy { AndroidReports(this) }
}

internal class AndroidReports(application: Application) {
    private val prefs = application.getSharedPreferences("kid-sprout-telemetry-v1", 0)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val manager = application.getSystemService(ActivityManager::class.java)
    private val packageName = application.packageName
    @Suppress("DEPRECATION")
    private val version = runCatching {
        application.packageManager.getPackageInfo(packageName, 0).versionName
    }.getOrNull().orEmpty()
    private var started = false
    private var previous: Thread.UncaughtExceptionHandler? = null
    private var handler: Thread.UncaughtExceptionHandler? = null
    val client = Telemetry(
        scope, version, runCatching { prefs.getString("state", null) }.getOrNull(),
        persist = ::persist, send = ::postReport,
        forget = { prefs.edit(commit = true) { remove("state") } }
    )

    // The KTX edit helper discards the commit result; never transmit an unsaved installation ID.
    @android.annotation.SuppressLint("UseKtx")
    private fun persist(value: String) = prefs.edit().putString("state", value).commit()

    init { monitor(true) }

    fun setCrashReportsEnabled(enabled: Boolean) {
        val saved = client.setCrashReportsEnabled(enabled)
        if (saved) monitor(true)
    }

    fun start() {
        if (started) return
        started = true
        scope.launch {
            val exits = withContext(Dispatchers.IO) {
                runCatching { readExits() }.getOrDefault(emptyList())
            }
            client.start(exits)
        }
    }

    private fun monitor(enabled: Boolean) {
        if (Build.VERSION.SDK_INT >= 30) {
            // Mark the process with just its version, so an upgrade can report the old release.
            runCatching { manager?.setProcessStateSummary(if (enabled) version.toByteArray() else null) }
            return
        }
        if (enabled && handler == null) {
            val original = Thread.getDefaultUncaughtExceptionHandler() ?: return
            previous = original
            handler = Thread.UncaughtExceptionHandler { thread, error ->
                try {
                    // No network, Throwable contents or stack collection on the dying thread.
                    runCatching {
                        prefs.edit(commit = true) {
                            putLong("exit", System.currentTimeMillis())
                            putString("exitVersion", version)
                        }
                    }
                } finally {
                    original.uncaughtException(thread, error)
                }
            }
            Thread.setDefaultUncaughtExceptionHandler(handler)
        }
    }

    private fun readExits(): List<SystemExit> {
        if (Build.VERSION.SDK_INT < 30) {
            val time = prefs.getLong("exit", 0)
            val oldVersion = prefs.getString("exitVersion", null) ?: return emptyList()
            prefs.edit { remove("exit"); remove("exitVersion") }
            return listOf(SystemExit(time, oldVersion, Issue.ProcessCrash))
        }
        return manager?.getHistoricalProcessExitReasons(packageName, 0, 20).orEmpty().mapNotNull { exit ->
            if (exit.processName != packageName) return@mapNotNull null
            val issue = when (exit.reason) {
                ApplicationExitInfo.REASON_CRASH -> Issue.ProcessCrash
                ApplicationExitInfo.REASON_CRASH_NATIVE -> Issue.NativeCrash
                else -> return@mapNotNull null
            }
            val oldVersion = exit.processStateSummary?.toString(Charsets.UTF_8) ?: return@mapNotNull null
            SystemExit(exit.timestamp, oldVersion, issue)
        }
    }
}

private suspend fun postReport(url: String, body: ByteArray): ReportReply {
    val result = postHttp(HttpPost(url, body, timeoutMs = 2000))
    return ReportReply.from(result.status, result.retryAfter, result.json)
}

internal class HttpPost(
    val url: String,
    val body: ByteArray,
    val contentType: String = "application/json",
    val timeoutMs: Int = 15_000
)

internal class HttpResult(val status: Int, val retryAfter: String? = null, val json: String = "")

internal suspend fun postHttp(post: HttpPost): HttpResult =
    withTimeoutOrNull(post.timeoutMs.toLong()) {
        suspendCancellableCoroutine { continuation ->
            Dispatchers.IO.dispatch(continuation.context) {
                var connection: HttpsURLConnection? = null
                try {
                    if (!continuation.isActive) return@dispatch
                    // This app uses no CookieHandler. Do not inherit one from a future SDK.
                    if (CookieHandler.getDefault() != null) {
                        continuation.resume(HttpResult(0))
                        return@dispatch
                    }
                    val request = URL(post.url).openConnection() as HttpsURLConnection
                    connection = request
                    request.requestMethod = "POST"
                    request.instanceFollowRedirects = false
                    request.useCaches = false
                    request.connectTimeout = minOf(15_000, post.timeoutMs)
                    request.readTimeout = post.timeoutMs
                    request.doOutput = true
                    request.setFixedLengthStreamingMode(post.body.size)
                    request.setRequestProperty("Content-Type", post.contentType)
                    request.setRequestProperty("User-Agent", APP_ID)
                    continuation.invokeOnCancellation { request.disconnect() }
                    if (!continuation.isActive) return@dispatch
                    request.outputStream.use { it.write(post.body) }
                    val status = request.responseCode
                    val json = if (status == 200) request.inputStream.bufferedReader().use { it.readText() } else ""
                    continuation.resume(HttpResult(status, request.getHeaderField("Retry-After"), json))
                } catch (error: Exception) {
                    continuation.resumeWithException(error)
                } finally {
                    connection?.disconnect()
                }
            }
        }
    } ?: HttpResult(0)
