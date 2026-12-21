package com.feiwenchao.kidsprout

import com.google.gson.JsonParser
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import org.junit.Assert.*
import org.junit.Test
import java.util.UUID

class TelemetryTest {
    private val startupUrl = "https://api.feiwenchao.com/api/telemetry/v1/report"
    private val crashUrl = "https://api.feiwenchao.com/api/telemetry/v1/crash"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val ok = ReportReply.from(200, null, """{"code":0,"message":"ok","data":null}""")
    private var saved: String? = null
    private var clock = 1800000000000L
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
        }, { clock }, wait, forget = { saved = null }
    )

    @Test fun singleChoiceIsAtomicAndRememberedAcrossRestarts() {
        for (enabled in listOf(false, true)) {
            saved = null
            requests.clear()
            var writes = 0
            val reports = client(store = { writes++; saved = it; true })
            reports.start()
            reports.record(Issue.DraftRead)
            assertTrue(reports.needsInitialChoice)
            assertNull(saved)
            assertTrue(requests.isEmpty())
            reports.chooseReports(enabled)
            reports.chooseReports(!enabled)
            assertEquals(1, writes)
            assertFalse(reports.needsInitialChoice)
            val installation = JsonParser.parseString(saved).asJsonObject["installation"].asString
            assertEquals(enabled, installation.isNotEmpty())
            reports.record(Issue.DraftWrite)

            val restart = client()
            assertFalse(restart.needsInitialChoice)
            assertEquals(enabled, restart.reportsEnabled)
            restart.start()
            restart.record(Issue.DraftWrite)
            assertEquals(if (enabled) 2 else 0, requests.count { it.first.endsWith("/report") })
            assertEquals(if (enabled) 2 else 0, requests.count { it.first.endsWith("/crash") })

            restart.setReportsEnabled(false)
            val later = client()
            assertFalse(later.needsInitialChoice)
            assertFalse(later.reportsEnabled)
        }
    }

    @Test fun upgradeNeverExpandsPartialConsentOrReplaysDeclinedLogs() {
        for (startup in listOf(false, true)) for (diagnostics in listOf(false, true)) {
            val installation = UUID.randomUUID().toString()
            val pending = if (diagnostics) listOf(Event(clock / 1000, "1.0", Issue.DraftRead)) else emptyList()
            saved = com.google.gson.Gson().toJson(ReportState(installation = installation,
                startup = startup, since = if (diagnostics) clock else 0, pending = pending))
            requests.clear()
            val reports = client()
            assertFalse(reports.needsInitialChoice)
            reports.chooseReports(true)
            reports.start()
            assertEquals(startup && diagnostics, reports.reportsEnabled)
            if (startup && diagnostics) {
                assertEquals(2, requests.size)
            } else {
                assertTrue(requests.isEmpty())
                reports.setReportsEnabled(true)
                assertTrue(requests.single().first.endsWith("/report"))
                client().start()
                assertEquals(0, requests.count { it.first.endsWith("/crash") })
            }
        }
    }

    @Test fun oneSwitchEnablesBothReportsAndDeduplicatesStartup() {
        val reports = client()
        reports.start()
        reports.record(Issue.ImageExport)
        assertNull(saved)
        assertTrue(requests.isEmpty())
        reports.setReportsEnabled(true)
        reports.record(Issue.DraftWrite)
        reports.record(Issue.DraftWrite)
        assertEquals(2, requests.size)
        val crashRequest = requests.single { it.first.endsWith("/crash") }
        assertEquals(crashUrl, crashRequest.first)
        val crash = JsonParser.parseString(crashRequest.second).asJsonObject
        assertEquals("kid-sprout", crash["app_id"].asString)
        assertEquals("android", crash["os"].asString)
        assertEquals("error", crash["level"].asString)
        assertFalse(crash.has("event"))
        assertEquals(setOf("type", "message"), crash["exception"].asJsonObject.keySet())
        reports.start()
        reports.setReportsEnabled(false)
        reports.record(Issue.DrumPlayback)
        reports.setReportsEnabled(true)
        val restart = client()
        assertFalse(restart.needsInitialChoice)
        restart.start()
        assertEquals(3, requests.size)
        val events = requests.filter { it.first.endsWith("/report") }.map { (url, body) ->
            assertEquals(startupUrl, url)
            assertTrue(body.toByteArray().size <= 4096)
            val event = JsonParser.parseString(body).asJsonObject
            assertEquals("kid-sprout", event["app_id"].asString)
            assertEquals("startup", event["event"].asString)
            assertEquals(crash["installation_id"], event["installation_id"])
            assertEquals(4, UUID.fromString(event["installation_id"].asString).version())
            assertFalse(event.has("exception"))
            event["event_id"].asString
        }
        assertNotEquals(events.first(), events.last())
    }

    @Test fun retryBudgetRespectsRetryAfterWithoutChangingPayload() {
        val reports = client(reply = { if (requests.size == 1) ReportReply(429, 65) else ReportReply(503) })
        reports.setReportsEnabled(true)
        reports.start()
        assertEquals(3, requests.size)
        assertTrue(requests.all { it.first == startupUrl })
        assertEquals(1, requests.toSet().size)
        assertTrue(waits[0] >= 65000)
        assertTrue(waits[1] >= 30000)
        requests.clear()
        client(reply = { ReportReply(422) }).start()
        assertEquals(1, requests.size)
        requests.clear()
        client().start()
        assertEquals(1, requests.size)
        assertFalse(ReportReply.from(200, null, """{"code":"0"}""").accepted)
    }

    @Test fun crashHistoryKeepsOriginalDetailsAndDrainsInBatches() {
        val reports = client(reply = { ReportReply(200, accepted = false) })
        reports.setReportsEnabled(true)
        val old = clock
        clock += 60000
        val exits = (0..24).map { SystemExit(old + it * 1000L, "1.0", Issue.NativeCrash) }
        reports.start(exits + SystemExit(old - 1, "ignored", Issue.NativeCrash))
        val originals = requests.filter { it.first.endsWith("/crash") }
        assertEquals(5, originals.size)
        assertTrue(originals.all { it.first == crashUrl })
        requests.clear()
        client().start(exits)
        assertEquals(originals, requests.filter { it.first.endsWith("/crash") })
        val event = JsonParser.parseString(requests.first().second).asJsonObject
        assertEquals("1.0", event["version"].asString)
        assertEquals("fatal", event["level"].asString)
        assertEquals(old / 1000 + 5, event["timestamp"].asLong)
        repeat(4) { client().start(exits) }
        val crashes = requests.filter { it.first.endsWith("/crash") }
        assertEquals(20, crashes.size)
        assertEquals(20, crashes.toSet().size)
    }

    @Test fun revocationCancelsPendingAndExpiryDoesNotRequeue() {
        var cancelled = 0
        val reports = client(reply = { ReportReply(503) }, wait = {
            try { awaitCancellation() } finally { cancelled++ }
        })
        reports.start()
        reports.setReportsEnabled(true)
        reports.record(Issue.DraftRead)
        reports.setReportsEnabled(false)
        assertEquals(2, cancelled)
        assertFalse(client().reportsEnabled)
        requests.clear()
        val restart = client(reply = { ReportReply(200) })
        restart.setReportsEnabled(true)
        restart.start()
        assertTrue(requests.single().first.endsWith("/report"))
        restart.record(Issue.ImageExport)
        clock += 604801000L
        client().start()
        assertEquals(1, requests.count { it.first.endsWith("/crash") })
    }

    @Test fun cannotEnableWhenPersistenceFails() {
        val reports = client(store = { false })
        reports.chooseReports(true)
        assertTrue(reports.needsInitialChoice)
        assertFalse(reports.reportsEnabled)
        reports.chooseReports(false)
        assertFalse(reports.needsInitialChoice)
        reports.setReportsEnabled(true)
        reports.start()
        reports.record(Issue.ImageExport)
        assertFalse(reports.reportsEnabled)
        assertTrue(reports.storageFailure)
        assertTrue(requests.isEmpty())
    }

    @Test fun failedSaveDuringWithdrawalDoesNotRestoreOldConsent() {
        client().setReportsEnabled(true)
        val reports = client(store = { false })
        assertTrue(reports.reportsEnabled)
        reports.setReportsEnabled(false)
        assertTrue(reports.storageFailure)
        assertFalse(reports.reportsEnabled)
        assertFalse(client().reportsEnabled)
    }
}
