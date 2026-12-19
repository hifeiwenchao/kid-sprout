package com.feiwenchao.kidsprout

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.gson.Gson
import com.google.gson.JsonParser
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.random.Random

private val gson = Gson()
private val versionPattern = Regex("[a-zA-Z0-9][a-zA-Z0-9._+-]{0,63}")
private val uuidPattern = Regex("[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}")

internal enum class Issue(val description: String) {
    DraftRead("画板草稿读取失败"), DraftWrite("画板草稿保存失败"), ImageExport("图片导出失败"),
    DrumPlayback("鼓声播放失败"), ProcessCrash("应用异常退出"), NativeCrash("原生进程异常退出");

    val fatal get() = this == ProcessCrash || this == NativeCrash
}

// Queue only typed values: no Throwable, user input, paths or raw system crash dump.
internal data class Event(
    val timestamp: Long, val version: String, val issue: Issue? = null,
    val id: String = UUID.randomUUID().toString()
) {
    fun valid(now: Long) = timestamp in (now - if (issue == null) 86400 else 604800)..(now + 300)
        && version.matches(versionPattern) && id.matches(uuidPattern)

    fun body(installation: String): ByteArray {
        val fields = mutableMapOf<String, Any>(
            "app_id" to "kid-sprout", "installation_id" to installation, "event_id" to id,
            "version" to version, "os" to "android", "timestamp" to timestamp
        )
        if (issue == null) fields["event"] = "startup" else {
            fields["level"] = if (issue.fatal) "fatal" else "error"
            fields["exception"] = mapOf("type" to issue.name, "message" to issue.description)
        }
        return gson.toJson(fields).toByteArray(Charsets.UTF_8)
    }
}

internal data class ReportReply(val status: Int, val retryAfter: Long = 0, val accepted: Boolean = false) {
    val retryable get() = status == 0 || status == 429 || status in 500..599
    companion object {
        fun from(status: Int, retry: String?, json: String): ReportReply {
            val ok = status == 200 && runCatching {
                val code = JsonParser.parseString(json).asJsonObject.getAsJsonPrimitive("code")
                code.isNumber && code.asString == "0"
            }.getOrDefault(false)
            return ReportReply(status, retry?.toLongOrNull()?.coerceIn(0, 604801) ?: 0, ok)
        }
    }
}

internal data class ReportState(
    val initialChoiceMade: Boolean = false,
    val installation: String = "",
    val startup: Boolean = false,
    val since: Long = 0,
    val pending: List<Event> = emptyList(),
    val lastExit: Long = 0,
    val retryAt: Long = 0
)

internal data class SystemExit(val whenMs: Long, val version: String, val issue: Issue)

internal class Telemetry(
    private val scope: CoroutineScope,
    private val version: String,
    saved: String?,
    private val persist: (String) -> Boolean,
    private val send: suspend (String, ByteArray) -> ReportReply,
    private val now: () -> Long = System::currentTimeMillis,
    private val wait: suspend (Long) -> Unit = { delay(it) },
    private val forget: () -> Unit = {}
) {
    private val seconds get() = now() / 1000
    private var state by mutableStateOf(runCatching {
        val restored = gson.fromJson(saved, ReportState::class.java)
        // Older saves already have an installation ID. A first-launch refusal has none.
        require(restored.installation.matches(uuidPattern) || restored == ReportState(initialChoiceMade = true))
        require(restored.pending.size <= 20 && restored.pending.all { it.issue != null && it.valid(it.timestamp) })
        restored
    }.getOrDefault(ReportState()))
    val needsInitialChoice get() = !state.initialChoiceMade && state.installation.isEmpty()
    val startupEnabled get() = state.startup
    val diagnosticsEnabled get() = state.since > 0
    var storageFailure by mutableStateOf(false)
        private set
    private var launched = false
    private var startupSent = false
    private var startupJob: Job? = null
    private val jobs = mutableMapOf<String, Job>()
    private val lastIssue = mutableMapOf<Issue, Long>()

    private fun save(next: ReportState): Boolean {
        val updated = if (next.installation.isEmpty() && (next.startup || next.since > 0))
            next.copy(installation = UUID.randomUUID().toString()) else next
        storageFailure = !runCatching { persist(gson.toJson(updated)) }.getOrDefault(false)
        val revoking = (startupEnabled && !updated.startup) || (diagnosticsEnabled && updated.since == 0L)
        if (storageFailure && revoking) runCatching { forget() }
        if (!storageFailure || revoking) state = updated
        return !storageFailure
    }

    fun chooseReports(startup: Boolean, diagnostics: Boolean) {
        if (!needsInitialChoice) return
        val next = ReportState(initialChoiceMade = true, startup = startup, since = if (diagnostics) now() else 0)
        if (save(next)) reportStartup()
        else if (!startup && !diagnostics) state = next // Allow offline use even when storage is full.
    }

    fun setStartup(enabled: Boolean) {
        if (enabled == startupEnabled) return
        if (!enabled) startupJob?.cancel()
        if (save(state.copy(startup = enabled))) reportStartup()
    }

    fun setDiagnostics(enabled: Boolean) {
        if (enabled == diagnosticsEnabled) return
        if (!enabled) {
            jobs.values.toList().forEach { it.cancel() }
            jobs.clear()
            lastIssue.clear()
        }
        save(state.copy(since = if (enabled) now() else 0L, pending = emptyList(), lastExit = 0, retryAt = 0))
    }

    // Called only after Compose has drawn the app, never on a background service start.
    fun start(exits: List<SystemExit> = emptyList()) {
        if (launched) return
        launched = true
        if (diagnosticsEnabled) {
            val recent = exits.filter {
                it.issue.fatal && it.whenMs > maxOf(state.since, state.lastExit) &&
                    it.whenMs in (now() - 604800000)..(now() + 300000) && it.version.matches(versionPattern)
            }.distinctBy { it.whenMs }.sortedBy { it.whenMs }
            val pending = (state.pending.filter { it.valid(seconds) } +
                recent.map { Event(it.whenMs / 1000, it.version, it.issue) }).takeLast(20)
            val next = state.copy(pending = pending, lastExit = recent.lastOrNull()?.whenMs ?: state.lastExit)
            if (next == state || save(next)) pending.take(5).forEach(::schedule)
        }
        reportStartup()
    }

    private fun reportStartup() {
        if (!launched || !startupEnabled || startupSent) return
        startupSent = true
        val event = Event(seconds, version)
        startupJob = scope.launch { deliver(event) }
    }

    fun record(issue: Issue) {
        if (!diagnosticsEnabled || issue.fatal) return
        val time = seconds
        if (lastIssue[issue]?.let { time - it in 0..59 } == true) return
        lastIssue[issue] = time
        val event = Event(time, version, issue)
        val pending = (state.pending.filter { it.valid(time) } + event).takeLast(20)
        if (!save(state.copy(pending = pending))) return
        jobs.keys.toList().filter { id -> pending.none { it.id == id } }.forEach { jobs.remove(it)?.cancel() }
        schedule(event)
    }

    private fun schedule(event: Event) {
        if (event.id in jobs) return
        val job = scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY) {
            try { deliver(event) } finally { jobs.remove(event.id) }
        }
        jobs[event.id] = job
        job.start()
    }

    private suspend fun deliver(event: Event) {
        val crash = event.issue != null
        val endpoint = if (crash) "crash" else "report"
        val body = event.body(state.installation)
        for (attempt in 0..2) {
            while (crash && state.retryAt > now()) wait(state.retryAt - now())
            if (if (crash) !diagnosticsEnabled else !startupEnabled) return
            if (!event.valid(seconds)) break
            val result = try {
                send("https://www.feiwenchao.com/api/telemetry/v1/" + endpoint, body)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                ReportReply(0)
            }
            if (result.accepted) break
            if (!result.retryable) {
                if (result.status == 200) return
                break
            }
            val backoff = maxOf(if (attempt == 0) 5L else 30L, result.retryAfter) * 1000
            if (crash && (result.status == 429 || result.retryAfter > 0)) {
                save(state.copy(retryAt = maxOf(state.retryAt, now() + backoff)))
            }
            if (attempt == 2) return
            wait(backoff + Random.nextLong(1, 801))
        }
        if (crash) save(state.copy(pending = state.pending.filterNot { it.id == event.id }))
    }
}
