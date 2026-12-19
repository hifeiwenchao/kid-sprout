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

    @Test fun firstChoiceIsAtomicAndRememberedEvenWhenBothAreOff() {
        for (startup in listOf(false, true)) for (diagnostics in listOf(false, true)) {
            saved = null
            requests.clear()
            var writes = 0
            val reports = client(store = { writes++; saved = it; true })
            reports.start()
            reports.record(Issue.DraftRead)
            assertTrue(reports.needsInitialChoice)
            assertNull(saved)
            assertTrue(requests.isEmpty())
            reports.chooseReports(startup, diagnostics)
            reports.chooseReports(!startup, !diagnostics)
            assertEquals(1, writes)
            assertFalse(reports.needsInitialChoice)
            val installation = JsonParser.parseString(saved).asJsonObject["installation"].asString
            assertEquals(startup || diagnostics, installation.isNotEmpty())
            reports.record(Issue.DraftWrite)

            val restart = client()
            assertFalse(restart.needsInitialChoice)
            assertEquals(startup, restart.startupEnabled)
            assertEquals(diagnostics, restart.diagnosticsEnabled)
            restart.start()
            restart.record(Issue.DraftWrite)
            assertEquals(if (startup) 2 else 0, requests.count { it.first.endsWith("/report") })
            assertEquals(if (diagnostics) 2 else 0, requests.count { it.first.endsWith("/crash") })

            restart.setStartup(false)
            restart.setDiagnostics(false)
            val later = client()
            assertFalse(later.needsInitialChoice)
            assertFalse(later.startupEnabled)
            assertFalse(later.diagnosticsEnabled)
        }
    }

    @Test fun upgradeKeepsLegacyDecisionEvenAfterTurningEverythingOff() {
        saved = """{"installation":"${UUID.randomUUID()}","startup":false,"since":0}"""
        val reports = client()
        assertFalse(reports.needsInitialChoice)
        reports.chooseReports(true, true)
        reports.start()
        assertFalse(reports.startupEnabled)
        assertFalse(reports.diagnosticsEnabled)
        assertTrue(requests.isEmpty())
    }

    @Test fun optInIsSeparateAndStableAcrossRestart() {
        val reports = client()
        reports.start()
        reports.record(Issue.ImageExport)
        assertNull(saved)
        assertTrue(requests.isEmpty())
        reports.setDiagnostics(true)
        reports.record(Issue.DraftWrite)
        reports.record(Issue.DraftWrite)
        assertEquals(1, requests.size)
        assertEquals("https://www.feiwenchao.com/api/telemetry/v1/crash", requests.single().first)
        val crash = JsonParser.parseString(requests.single().second).asJsonObject
        assertEquals("kid-sprout", crash["app_id"].asString)
        assertEquals("android", crash["os"].asString)
        assertEquals("error", crash["level"].asString)
        assertFalse(crash.has("event"))
        assertEquals(setOf("type", "message"), crash["exception"].asJsonObject.keySet())
        reports.setStartup(true)
        reports.start()
        reports.setStartup(false)
        reports.setStartup(true)
        reports.setDiagnostics(false)
        val restart = client()
        assertFalse(restart.needsInitialChoice)
        restart.start()
        restart.record(Issue.DrumPlayback)
        assertEquals(3, requests.size)
        val events = requests.drop(1).map { (url, body) ->
            assertEquals("https://www.feiwenchao.com/api/telemetry/v1/report", url)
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
        reports.setStartup(true)
        reports.start()
        assertEquals(3, requests.size)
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
        reports.setDiagnostics(true)
        val old = clock
        clock += 60000
        val exits = (0..24).map { SystemExit(old + it * 1000L, "1.0", Issue.NativeCrash) }
        reports.start(exits + SystemExit(old - 1, "ignored", Issue.NativeCrash))
        assertEquals(5, requests.size)
        val originals = requests.toList()
        requests.clear()
        client().start(exits)
        assertEquals(originals, requests)
        val event = JsonParser.parseString(requests.first().second).asJsonObject
        assertEquals("1.0", event["version"].asString)
        assertEquals("fatal", event["level"].asString)
        assertEquals(old / 1000 + 5, event["timestamp"].asLong)
        repeat(4) { client().start(exits) }
        assertEquals(20, requests.size)
        assertEquals(20, requests.toSet().size)
    }

    @Test fun revocationCancelsPendingAndExpiryDoesNotRequeue() {
        var cancelled = false
        val reports = client(reply = { ReportReply(503) }, wait = {
            try { awaitCancellation() } finally { cancelled = true }
        })
        reports.start()
        reports.setDiagnostics(true)
        reports.record(Issue.DraftRead)
        reports.setDiagnostics(false)
        assertTrue(cancelled)
        assertFalse(client().diagnosticsEnabled)
        requests.clear()
        val restart = client(reply = { ReportReply(200) })
        restart.setDiagnostics(true)
        restart.start()
        assertTrue(requests.isEmpty())
        restart.record(Issue.ImageExport)
        clock += 604801000L
        client().start()
        assertEquals(1, requests.size)
    }

    @Test fun cannotEnableWhenPersistenceFails() {
        val reports = client(store = { false })
        reports.chooseReports(true, true)
        assertTrue(reports.needsInitialChoice)
        assertFalse(reports.startupEnabled)
        assertFalse(reports.diagnosticsEnabled)
        reports.chooseReports(false, false)
        assertFalse(reports.needsInitialChoice)
        reports.setStartup(true)
        reports.setDiagnostics(true)
        reports.start()
        reports.record(Issue.ImageExport)
        assertFalse(reports.startupEnabled)
        assertFalse(reports.diagnosticsEnabled)
        assertTrue(reports.storageFailure)
        assertTrue(requests.isEmpty())
    }

    @Test fun failedSaveDuringWithdrawalDoesNotRestoreOldConsent() {
        client().setDiagnostics(true)
        val reports = client(store = { false })
        assertTrue(reports.diagnosticsEnabled)
        reports.setDiagnostics(false)
        assertTrue(reports.storageFailure)
        assertFalse(reports.diagnosticsEnabled)
        assertFalse(client().diagnosticsEnabled)
    }
}
