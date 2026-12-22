package com.feiwenchao.kidsprout

import com.google.gson.Gson
import com.google.gson.JsonParser
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.junit.Assert.*
import org.junit.Test
import java.util.UUID

class TelemetryTest {
    private val startupUrl = "https://api.feiwenchao.com/api/telemetry/v1/report"
    private val crashUrl = "https://api.feiwenchao.com/api/telemetry/v1/crash"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val ok = ReportReply.from(200, null, """{"code":0,"message":"ok","data":null}""")
    private var saved: String? = null
    private var clock = 1_800_000_000_000L
    private val requests = mutableListOf<Pair<String, String>>()
    private val waits = mutableListOf<Long>()

    private fun client(
        reply: () -> ReportReply = { ok },
        wait: suspend (Long) -> Unit = { waits.add(it); clock += it },
        store: (String) -> Boolean = { saved = it; true }
    ) = Telemetry(
        scope, "2.0", saved, store, { url, body ->
            requests.add(url to body.toString(Charsets.UTF_8))
            reply()
        }, { clock }, wait
    )

    @Test fun startupIsAutomaticAndInstallationPersists() {
        saved = null
        requests.clear()
        val first = client()
        first.start()
        assertEquals(1, requests.size)
        val startup = JsonParser.parseString(requests.single().second).asJsonObject
        assertEquals(startupUrl, requests.single().first)
        assertEquals("startup", startup["event"].asString)
        assertFalse(first.crashReportsEnabled)
        val installation = startup["installation_id"].asString

        val second = client()
        second.start()
        assertEquals(2, requests.size)
        val upgraded = JsonParser.parseString(requests.last().second).asJsonObject
        assertEquals(startupUrl, requests.last().first)
        assertEquals(installation, upgraded["installation_id"].asString)
        assertNotEquals(startup["event_id"].asString, upgraded["event_id"].asString)
    }

    @Test fun crashStaysLocalUntilAllowedThenSends() {
        saved = null
        requests.clear()
        val first = client()
        first.start()
        first.record(Issue.DraftRead)
        assertEquals(1, requests.count { it.first == startupUrl })

        val next = client()
        next.start()
        assertTrue(next.shouldPromptCrashChoice)
        assertTrue(requests.none { it.first == crashUrl })
        next.setCrashReportsEnabled(true)
        assertTrue(next.crashReportsEnabled)
        assertEquals(1, requests.count { it.first == crashUrl })
        assertTrue(nextState().pending.isEmpty())
    }

    @Test fun deniedCrashCooldownAndManualAllow() {
        saved = null
        requests.clear()
        val first = client()
        first.start()
        first.record(Issue.ImageExport)
        val restart = client()
        restart.start()
        assertTrue(restart.shouldPromptCrashChoice)
        restart.setCrashReportsEnabled(false)
        restart.record(Issue.DraftWrite)

        clock += 2 * 86_400_000L
        val withinCooldown = client()
        withinCooldown.start()
        assertFalse(withinCooldown.shouldPromptCrashChoice)
        assertTrue(requests.none { it.first == crashUrl })
        withinCooldown.setCrashReportsEnabled(true)
        assertTrue(requests.any { it.first == crashUrl })
    }

    @Test fun expiredDenialPromptsOnlyWhenPendingExists() {
        saved = null
        requests.clear()
        val client = client()
        client.start()
        client.setCrashReportsEnabled(false)
        clock += 31 * 86_400_000L
        val noPending = client()
        noPending.start()
        assertFalse(noPending.shouldPromptCrashChoice)
        noPending.record(Issue.DraftRead)
        val pending = client()
        pending.start()
        assertTrue(pending.shouldPromptCrashChoice)
    }

    @Test fun legacyUnifiedConsentMigratesToCrashPermission() {
        saved = Gson().toJson(ReportState(
            initialChoiceMade = true, installation = UUID.randomUUID().toString(), startup = true, since = clock
        ))
        requests.clear()
        val reports = client()
        assertTrue(reports.crashReportsEnabled)
        reports.start()
        assertFalse(reports.shouldPromptCrashChoice)
    }

    @Test fun crashHistoryIsStoredWithoutConsentAndReplayedAfterAllow() {
        saved = null
        requests.clear()
        val first = client()
        val old = clock
        first.start(listOf(SystemExit(old, "1.0", Issue.NativeCrash)))
        assertTrue(requests.none { it.first == crashUrl })

        val restart = client()
        restart.start(listOf(SystemExit(old, "1.0", Issue.NativeCrash)))
        assertTrue(restart.shouldPromptCrashChoice)
        restart.setCrashReportsEnabled(true)
        val crash = requests.first { it.first == crashUrl }
        val event = JsonParser.parseString(crash.second).asJsonObject
        assertEquals("1.0", event["version"].asString)
        assertEquals("fatal", event["level"].asString)
    }

    @Test fun boundedStartupRetryKeepsOriginalPayload() {
        saved = null
        requests.clear()
        waits.clear()
        val reports = client(reply = { if (requests.size == 1) ReportReply(429, 65) else ReportReply(503) })
        reports.start()
        assertEquals(3, requests.size)
        assertTrue(requests.all { it.first == startupUrl })
        assertEquals(1, requests.map { it.second }.toSet().size)
        assertTrue(waits[0] >= 65_000)
        assertTrue(waits[1] >= 30_000)
    }

    @Test fun installationPersistenceFailureSkipsAutomaticStartup() {
        saved = null
        requests.clear()
        val reports = client(store = { false })
        reports.start()
        assertTrue(reports.storageFailure)
        assertTrue(requests.isEmpty())
    }

    @Test fun crashChoiceStaysOpenWhenPreferenceCannotBeSaved() {
        saved = null
        requests.clear()
        val first = client()
        first.start()
        first.record(Issue.DraftRead)

        var fail = false
        val reports = client(store = { value -> if (fail) false else { saved = value; true } })
        reports.start()
        assertTrue(reports.shouldPromptCrashChoice)

        fail = true
        assertFalse(reports.setCrashReportsEnabled(true))
        assertTrue(reports.storageFailure)
        assertTrue(reports.shouldPromptCrashChoice)
        assertFalse(reports.crashReportsEnabled)
    }

    private fun nextState(): ReportState = Gson().fromJson(saved, ReportState::class.java)
}
