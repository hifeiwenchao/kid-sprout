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

    init { if (client.diagnosticsEnabled) monitor(true) }

    fun chooseReports(startup: Boolean, diagnostics: Boolean) {
        if (!client.needsInitialChoice) return
        client.chooseReports(startup, diagnostics)
        if (client.diagnosticsEnabled) monitor(true)
    }

    fun setDiagnostics(enabled: Boolean) {
        client.setDiagnostics(enabled)
        monitor(client.diagnosticsEnabled)
    }

    fun start() {
        if (started) return
        started = true
        scope.launch {
            val exits = if (client.diagnosticsEnabled) withContext(Dispatchers.IO) {
                runCatching { readExits() }.getOrDefault(emptyList())
            } else emptyList()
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
        } else if (!enabled) {
            if (handler != null && Thread.getDefaultUncaughtExceptionHandler() === handler) {
                Thread.setDefaultUncaughtExceptionHandler(previous)
            }
            handler = null
            prefs.edit { remove("exit"); remove("exitVersion") }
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

private suspend fun postReport(url: String, body: ByteArray): ReportReply =
    withTimeoutOrNull(2000) {
        suspendCancellableCoroutine { continuation ->
            Dispatchers.IO.dispatch(continuation.context) {
                var connection: HttpsURLConnection? = null
                try {
                    if (!continuation.isActive) return@dispatch
                    // This app uses no CookieHandler. Do not inherit one from a future SDK.
                    if (CookieHandler.getDefault() != null) {
                        continuation.resume(ReportReply(0))
                        return@dispatch
                    }
                    val request = URL(url).openConnection() as HttpsURLConnection
                    connection = request
                    request.requestMethod = "POST"
                    request.instanceFollowRedirects = false
                    request.useCaches = false
                    request.connectTimeout = 2000
                    request.readTimeout = 2000
                    request.doOutput = true
                    request.setFixedLengthStreamingMode(body.size)
                    request.setRequestProperty("Content-Type", "application/json")
                    request.setRequestProperty("User-Agent", "kid-sprout")
                    continuation.invokeOnCancellation { request.disconnect() }
                    if (!continuation.isActive) return@dispatch
                    request.outputStream.use { it.write(body) }
                    val status = request.responseCode
                    val json = if (status == 200) request.inputStream.bufferedReader().use { it.readText() } else ""
                    continuation.resume(ReportReply.from(status, request.getHeaderField("Retry-After"), json))
                } catch (error: Exception) {
                    continuation.resumeWithException(error)
                } finally {
                    connection?.disconnect()
                }
            }
        }
    } ?: ReportReply(0)
