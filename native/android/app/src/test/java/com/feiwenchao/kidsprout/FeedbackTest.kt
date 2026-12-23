package com.feiwenchao.kidsprout

import com.google.gson.Gson
import com.google.gson.JsonParser
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.time.Instant
import java.util.UUID

class FeedbackTest {
    private val api = "https://api.feiwenchao.com/api/telemetry/v1/"
    private val oss = "https://kid-sprout.oss-cn-shanghai.aliyuncs.com"
    private val receipt = UUID.randomUUID().toString()
    private val success = HttpResult(200, json = """{"code":0,"data":{"feedback_id":"$receipt"}}""")
    private var now = Instant.ofEpochSecond(1_800_000_000)
    private val requests = mutableListOf<HttpPost>()
    private val waits = mutableListOf<Long>()
    private val uploaded = HttpResult(201)
    private val photo = FeedbackScreenshot(byteArrayOf(1, 2, 3, 4))

    private fun client(vararg results: HttpResult): FeedbackSubmission {
        val replies = results.toMutableList()
        return FeedbackSubmission(send = { request ->
            requests += request
            assertTrue("Unexpected request", replies.isNotEmpty())
            replies.removeAt(0)
        }, now = { now }, wait = { millis ->
            waits += millis
            now = now.plusMillis(millis)
        })
    }

    private fun body(index: Int) = requests[index].let { request ->
        assertEquals("application/json", request.contentType)
        assertTrue(request.body.size <= 32768)
        val fields = JsonParser.parseString(request.body.toString(Charsets.UTF_8)).asJsonObject
        assertEquals("kid-sprout", fields["app_id"].asString)
        assertTrue(fields["request_id"].asString.matches(uuidPattern))
        fields
    }

    private fun forms(vararg ids: String, url: String = oss, lifetime: Long = 300): HttpResult {
        val uploads = ids.map { id ->
            mapOf(
                "upload_id" to id, "upload_url" to url, "expires_at" to now.plusSeconds(lifetime).toString(),
                "bind_expires_at" to now.plusSeconds(lifetime + 1800).toString(),
                "fields" to mapOf(
                    "key" to "incoming/$id.jpg", "Content-Type" to "image/jpeg", "success_action_status" to "201",
                    "policy" to "example", "x-oss-signature" to "test", "additional" to "preserved"
                )
            )
        }
        return HttpResult(200, json = Gson().toJson(mapOf("code" to 0, "data" to mapOf("uploads" to uploads))))
    }

    @Test fun validatesUnicodeTextEmailAndScreenshotLimits() {
        assertNotNull(FeedbackDraft(content = " \t\n").validationError)
        val content = "🌱".repeat(1998) + "e\u0301"
        assertEquals(2000, FeedbackDraft(content = content).characterCount)
        assertNull(FeedbackDraft(content = content).validationError)
        assertNotNull(FeedbackDraft(content = content + "a").validationError)
        assertNotNull(FeedbackDraft(content = "建议\u007f").validationError)
        for (email in listOf("a", "a@b", " user@example.com", "a@b.co\n", "a@b.co,c@d.cn", "Name <a@b.co>", "a..b@c.co")) {
            assertNotNull(FeedbackDraft(content = "建议", email = email).validationError)
        }
        assertNull(FeedbackDraft(content = "建议", email = "parent+app@example.com").validationError)
        assertNotNull(FeedbackDraft(screenshots = List(4) { photo }).validationError)
        assertThrows(IllegalArgumentException::class.java) { FeedbackScreenshot(ByteArray(5 * 1024 * 1024 + 1)) }
    }

    @Test fun textIsIndependentAndRequiresCompleteReceipt() = runBlocking {
        val client = client(
            HttpResult(200, json = """{"code":1,"data":{"feedback_id":"$receipt"}}"""),
            HttpResult(200, json = """{"code":0,"data":{"feedback_id":"bad"}}"""), success
        )
        client.submit(FeedbackDraft())
        assertTrue(requests.isEmpty())
        val draft = FeedbackDraft(FeedbackCategory.SUGGESTION, "你好\r\n建议\t🌱")
        repeat(2) {
            client.submit(draft)
            assertNull(client.receipt)
            assertTrue(client.awaitingReceipt)
        }
        client.submit(draft)
        client.submit(draft)
        assertEquals(3, requests.size)
        assertEquals(receipt, client.receipt)
        assertEquals(api + "feedback/submit", requests.first().url)
        val fields = body(0)
        assertEquals(setOf("app_id", "request_id", "category", "content", "os"), fields.keySet())
        assertEquals("suggestion", fields["category"].asString)
        assertEquals("你好\n建议\t🌱", fields["content"].asString)
        assertEquals("android", fields["os"].asString)
    }

    @Test fun retriesOnlyMissingImageAndRestoresReceiptAfterExpiry() = runBlocking {
        val ids = List(3) { UUID.randomUUID().toString() }
        val client = client(
            forms(ids[0], ids[1]), uploaded, HttpResult(503), forms(ids[2]), uploaded,
            HttpResult(0), HttpResult(0), HttpResult(0), success
        )
        client.submit(FeedbackDraft(screenshots = listOf(photo, FeedbackScreenshot(byteArrayOf(5)))))
        assertTrue(client.awaitingReceipt)
        assertEquals(8, requests.size)
        val initial = body(0)
        assertEquals(api + "oss_token", requests[0].url)
        assertEquals(setOf("app_id", "request_id", "scene", "files"), initial.keySet())
        assertEquals("feedback_screenshot", initial["scene"].asString)
        val files = initial["files"].asJsonArray
        assertEquals(2, files.size())
        assertEquals(photo.jpeg.size, files[0].asJsonObject["size"].asInt)
        assertEquals("image/jpeg", files[0].asJsonObject["content_type"].asString)
        val upload = requests[1]
        assertEquals(oss, upload.url)
        assertTrue(upload.contentType.startsWith("multipart/form-data; boundary="))
        val boundary = upload.contentType.substringAfter("boundary=")
        val multipart = upload.body.toString(Charsets.UTF_8)
        assertTrue(multipart.contains("name=\"additional\"\r\n\r\npreserved"))
        val file = "name=\"file\"; filename=\"screenshot\"\r\nContent-Type: image/jpeg\r\n\r\n"
        assertTrue(multipart.endsWith(file + photo.jpeg.toString(Charsets.UTF_8) + "\r\n--$boundary--\r\n"))
        val retry = body(3)
        assertEquals(1, retry["files"].asJsonArray.size())
        assertEquals(1, retry["files"].asJsonArray[0].asJsonObject["size"].asInt)
        val submit = body(5)
        assertEquals(setOf("app_id", "request_id", "category", "os", "upload_ids"), submit.keySet())
        assertEquals(listOf(ids[0], ids[2]), submit["upload_ids"].asJsonArray.map { it.asString })
        assertTrue(requests[5].timeoutMs > 45000)
        assertEquals(initial["request_id"], retry["request_id"])
        assertEquals(initial["request_id"], submit["request_id"])
        now = now.plusSeconds(3600)
        client.submit(FeedbackDraft())
        assertEquals(receipt, client.receipt)
        assertEquals(9, requests.size)
        assertTrue(requests.drop(5).all { it === requests[5] })
    }

    @Test fun rejectedUploadNeverSilentlySubmitsText() = runBlocking {
        val id = UUID.randomUUID().toString()
        val client = client(
            forms(id, url = "$oss.example.com"), forms(id, lifetime = -1),
            forms(id), HttpResult(200), HttpResult(403)
        )
        val draft = FeedbackDraft(content = "问题", screenshots = listOf(photo))
        repeat(4) {
            client.submit(draft)
            assertNotNull(client.failure)
            assertFalse(client.awaitingReceipt)
        }
        assertTrue(requests.none { it.url == api + "feedback/submit" })
        assertEquals(1, requests.count { it.url == oss })
    }

    @Test fun validationAllowsCorrectionButConflictStopsRetries() = runBlocking {
        val client = client(HttpResult(422), HttpResult(409))
        val draft = FeedbackDraft(content = "建议")
        client.submit(draft)
        assertFalse(client.awaitingReceipt)
        client.submit(draft.copy(email = "parent@example.com"))
        assertTrue(client.conflicted)
        client.submit(draft)
        assertEquals(2, requests.size)
        assertEquals("parent@example.com", body(1)["email"].asString)
        assertEquals(body(0)["request_id"], body(1)["request_id"])
    }

    @Test fun rateLimitAppliesToAutomaticAndManualRetries() = runBlocking {
        val limit = HttpResult(429, "60")
        val client = client(limit, limit, limit, success)
        val draft = FeedbackDraft(content = "建议")
        client.submit(draft)
        client.submit(draft)
        assertEquals(listOf(60_000L, 60_000L), waits)
        assertEquals(3, requests.size)
        now = now.plusSeconds(60)
        client.submit(draft)
        assertEquals(receipt, client.receipt)
    }

    @Test fun explicitlyRemovingScreenshotsAllowsTextDuringUploadCooldown() = runBlocking {
        val client = client(HttpResult(429, "3600"), success)
        val draft = FeedbackDraft(content = "建议", screenshots = listOf(photo))
        client.submit(draft)
        client.submit(draft)
        assertEquals(1, requests.size)
        assertFalse(client.awaitingReceipt)
        client.submit(draft.copy(screenshots = emptyList()))
        assertEquals(receipt, client.receipt)
        assertFalse(body(1).has("upload_ids"))
        assertEquals(body(0)["request_id"], body(1)["request_id"])
    }

    @Test fun correctedFeedbackReusesValidScreenshotAndRefreshesOnlyExpiredOne() = runBlocking {
        val ids = List(4) { UUID.randomUUID().toString() }
        val draft = FeedbackDraft(content = "描述", screenshots = listOf(photo, FeedbackScreenshot(byteArrayOf(5))))
        val client = client(
            forms(ids[0], ids[1]), uploaded, HttpResult(403),
            forms(ids[2], lifetime = 900), uploaded, HttpResult(422),
            forms(ids[3], lifetime = 2400), uploaded, success
        )
        client.submit(draft)
        assertFalse(client.awaitingReceipt)
        now = now.plusSeconds(600)
        client.submit(draft)
        assertFalse(client.awaitingReceipt)
        assertEquals(listOf(ids[0], ids[2]), body(5)["upload_ids"].asJsonArray.map { it.asString })
        now = now.plusSeconds(1500)
        client.submit(draft.copy(content = "补充描述"))
        assertEquals(receipt, client.receipt)
        assertEquals(1, body(6)["files"].asJsonArray.size())
        assertEquals(listOf(ids[3], ids[2]), body(8)["upload_ids"].asJsonArray.map { it.asString })
        assertEquals("补充描述", body(8)["content"].asString)
    }

    @Test fun cancellationDuringBackoffKeepsOriginalRequest() = runBlocking {
        val client = FeedbackSubmission(send = { requests += it; throw IOException() },
            wait = { throw CancellationException() })
        try {
            client.submit(FeedbackDraft(content = "建议"))
            fail("Expected cancellation")
        } catch (_: CancellationException) {
            assertEquals(1, requests.size)
            assertTrue(client.awaitingReceipt)
            assertNull(client.progress)
        }
    }
}
