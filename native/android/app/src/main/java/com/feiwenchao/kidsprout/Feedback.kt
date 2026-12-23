package com.feiwenchao.kidsprout

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.gson.Gson
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.time.Instant
import java.util.UUID

internal enum class FeedbackCategory(val title: String) {
    BUG("问题"), SUGGESTION("建议"), OTHER("其他")
}

internal class FeedbackScreenshot(val jpeg: ByteArray) {
    val id: UUID = UUID.randomUUID()

    init { require(jpeg.size in 1..5 * 1024 * 1024) }
}

private val emailPattern = Regex("""[^\s\p{Z}\p{Cc}@<>,;:()\[\]\\".]+(?:\.[^\s\p{Z}\p{Cc}@<>,;:()\[\]\\".]+)*@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+""")

internal data class FeedbackDraft(
    val category: FeedbackCategory = FeedbackCategory.OTHER,
    val content: String = "",
    val email: String = "",
    val screenshots: List<FeedbackScreenshot> = emptyList()
) {
    val text = content.replace("\r\n", "\n").replace('\r', '\n')
    val characterCount = text.codePointCount(0, text.length)
    val validationError: String? = when {
        characterCount > 2000 -> "反馈内容最多 2000 字。"
        text.any { (it.code < 32 && it != '\n' && it != '\t') || it.code == 127 } ->
            "反馈内容含有不支持的字符，请检查后再试。"
        email.isNotEmpty() && (email.codePointCount(0, email.length) > 254 || !email.matches(emailPattern)) ->
            "请填写一个有效的联系邮箱，或留空。"
        screenshots.size > 3 -> "最多可添加 3 张截图。"
        text.isBlank() && screenshots.isEmpty() -> "请填写反馈内容或添加截图。"
        else -> null
    }
}

private const val FORM_ERROR = "暂时无法获取上传凭证，请重试。也可以移除截图后提交文字。"
private const val UPLOAD_ERROR = "截图上传失败，请重试或更换截图。"
private const val EXPIRED = "截图已过期，请重试以补传。"
private const val INVALID = "请检查内容和邮箱。如截图无效，请移除后重新添加。"
private const val UNCERTAIN = "暂未确认提交结果，请重试获取原回执。"
private const val CONFLICT = "该编号已用于其他反馈，请关闭后重新填写。"
private val ossUrl = Regex("""https://kid-sprout\.oss-[a-z0-9-]+\.aliyuncs\.com/?""")
private val formField = Regex("[a-zA-Z0-9_.-]+")
private val feedbackJson = Gson()

private class FeedbackError(val description: String) : Exception()

private fun HttpResult.payload(): JsonObject? {
    if (status != 200) return null
    return runCatching {
        val envelope = JsonParser.parseString(json).asJsonObject
        val code = envelope.getAsJsonPrimitive("code")
        if (code.isNumber && code.asString == "0") envelope.getAsJsonObject("data") else null
    }.getOrNull()
}

private class UploadForm(json: JsonObject) {
    val id = json["upload_id"].asString
    private val url = json["upload_url"].asString
    val expiresAt: Instant = Instant.parse(json["expires_at"].asString)
    val bindUntil: Instant = Instant.parse(json["bind_expires_at"].asString)
    private val fields = json.getAsJsonObject("fields").entrySet().associate { (name, value) ->
        require(name.matches(formField) && !name.equals("file", ignoreCase = true) && value.asJsonPrimitive.isString)
        name to value.asString
    }

    init {
        require(id.matches(uuidPattern) && url.matches(ossUrl))
        require(fields["Content-Type"] == "image/jpeg" && fields["success_action_status"] == "201")
        require(listOf("key", "policy", "x-oss-signature").all { !fields[it].isNullOrEmpty() })
        require(bindUntil >= expiresAt)
    }

    fun request(image: FeedbackScreenshot): HttpPost {
        val boundary = "Sprout-" + UUID.randomUUID()
        val bytes = ByteArrayOutputStream(image.jpeg.size + 4096)
        for ((name, value) in fields) {
            bytes.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n".toByteArray())
        }
        bytes.write("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"screenshot\"\r\nContent-Type: image/jpeg\r\n\r\n".toByteArray())
        bytes.write(image.jpeg)
        bytes.write("\r\n--$boundary--\r\n".toByteArray())
        return HttpPost(url, bytes.toByteArray(), "multipart/form-data; boundary=$boundary", 75_000)
    }
}

// A single feedback dialog owns its request ID and private in-memory retry state.
internal class FeedbackSubmission(
    private val send: suspend (HttpPost) -> HttpResult = ::postHttp,
    private val now: () -> Instant = Instant::now,
    private val wait: suspend (Long) -> Unit = { delay(it) }
) {
    private val requestId = UUID.randomUUID().toString()
    private class Uploaded(val id: String, val expiry: Instant)
    private val uploaded = mutableMapOf<UUID, Uploaded>()
    private var pending: HttpPost? = null
    private var retryAt = Instant.MIN
    val awaitingReceipt get() = pending != null
    var progress by mutableStateOf<String?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var receipt by mutableStateOf<String?>(null)
        private set
    var conflicted by mutableStateOf(false)
        private set

    suspend fun submit(draft: FeedbackDraft) {
        if (progress != null || receipt != null || conflicted) return
        failure = null
        progress = "正在提交…"
        try {
            // Upload quotas are separate. Removing all images explicitly allows a text submission.
            if (retryAt > now() && (awaitingReceipt || draft.screenshots.isNotEmpty())) {
                val seconds = (retryAt.toEpochMilli() - now().toEpochMilli() + 999) / 1000
                throw FeedbackError("请求过于频繁，请在 $seconds 秒后重试。")
            }
            // Replay the exact submit before checking expiry or requesting replacement uploads.
            val request = pending ?: prepare(draft).also { pending = it }
            progress = "正在提交…"
            val result = post(request)
            when (result.status) {
                400, 403, 413, 415, 422 -> {
                    pending = null
                    if (result.status == 403) {
                        uploaded.clear()
                        throw FeedbackError("反馈服务暂时不可用，请稍后再试。")
                    }
                    throw FeedbackError(INVALID)
                }
            }
            val id = result.payload()?.get("feedback_id")?.asString
            if (id == null || !id.matches(uuidPattern)) throw FeedbackError(UNCERTAIN)
            receipt = id
            pending = null
            uploaded.clear()
        } catch (cancelled: CancellationException) {
            if (awaitingReceipt) failure = UNCERTAIN
            throw cancelled
        } catch (error: FeedbackError) {
            failure = error.description
        } catch (_: Exception) {
            failure = if (awaitingReceipt) UNCERTAIN else UPLOAD_ERROR
        } finally {
            progress = null
        }
    }

    private suspend fun prepare(draft: FeedbackDraft): HttpPost {
        draft.validationError?.let { throw FeedbackError(it) }
        val ids = upload(draft.screenshots)
        currentCoroutineContext().ensureActive()
        val fields = mutableMapOf<String, Any>("category" to draft.category.name.lowercase(), "os" to "android")
        if (draft.text.isNotBlank()) fields["content"] = draft.text
        if (draft.email.isNotEmpty()) fields["email"] = draft.email
        if (ids.isNotEmpty()) fields["upload_ids"] = ids
        return request("feedback/submit", fields, if (ids.isEmpty()) 15_000 else 75_000)
    }

    private fun request(endpoint: String, fields: Map<String, Any>, timeoutMs: Int = 15_000): HttpPost {
        val body = fields + mapOf("app_id" to APP_ID, "request_id" to requestId)
        val bytes = feedbackJson.toJson(body).toByteArray()
        if (bytes.size > 32_768) throw FeedbackError(INVALID)
        return HttpPost("https://$TELEMETRY_HOST/api/telemetry/v1/$endpoint", bytes, timeoutMs = timeoutMs)
    }

    private suspend fun transmit(request: HttpPost): HttpResult {
        currentCoroutineContext().ensureActive()
        val response = try { send(request) } catch (_: IOException) { HttpResult(0) }
        currentCoroutineContext().ensureActive()
        return response
    }

    private suspend fun retry(result: HttpResult, attempt: Int): Boolean {
        if (result.status != 0 && result.status != 429 && result.status !in 500..599) return false
        val retryAfter = result.retryAfter?.toLongOrNull()?.coerceIn(0, 604_801) ?: 0
        val seconds = maxOf(if (attempt == 0) 2L else 5L, retryAfter)
        if (result.status == 429 || retryAfter > 0) retryAt = now().plusSeconds(seconds)
        if (attempt == 2 || seconds > 60) {
            if (result.status == 429) throw FeedbackError("请求过于频繁，请稍后再试。")
            return false
        }
        progress = "将在 $seconds 秒后重试…"
        wait(seconds * 1000)
        currentCoroutineContext().ensureActive()
        progress = if (awaitingReceipt) "正在提交…" else "正在准备截图…"
        return true
    }

    private suspend fun post(request: HttpPost): HttpResult {
        for (attempt in 0..2) {
            val result = transmit(request)
            if (result.status == 409) {
                conflicted = true
                throw FeedbackError(CONFLICT)
            }
            if (!retry(result, attempt)) return result
        }
        throw FeedbackError("反馈服务暂时不可用，请稍后再试。")
    }

    private suspend fun issue(missing: List<FeedbackScreenshot>): List<UploadForm> {
        progress = "正在准备截图…"
        val files = missing.map { mapOf("content_type" to "image/jpeg", "size" to it.jpeg.size) }
        val response = post(request("oss_token", mapOf("scene" to "feedback_screenshot", "files" to files)))
        if (response.status == 403) uploaded.clear()
        val uploads = runCatching {
            response.payload()?.getAsJsonArray("uploads")?.map { UploadForm(it.asJsonObject) }
        }.getOrNull()
        if (uploads == null || uploads.size != missing.size || uploads.distinctBy { it.id }.size != uploads.size) {
            throw FeedbackError(FORM_ERROR)
        }
        return uploads
    }

    private suspend fun upload(screenshots: List<FeedbackScreenshot>): List<String> {
        // Reserve a minute for first-time binding, which includes up to 45 seconds of image validation.
        fun usable(image: FeedbackScreenshot) = (uploaded[image.id]?.expiry ?: Instant.MIN) > now().plusSeconds(60)
        for (attempt in 0..2) {
            val missing = screenshots.filterNot(::usable)
            if (missing.isEmpty()) break
            val forms = issue(missing)
            for ((index, form) in forms.withIndex()) {
                if (form.expiresAt <= now()) throw FeedbackError(EXPIRED)
                progress = "正在上传截图 " + (index + 1) + "/" + missing.size + "…"
                val image = missing[index]
                val request = withContext(Dispatchers.Default) { form.request(image) }
                val result = transmit(request)
                // A lost OSS response needs a new form for this image, never a replay of the old form.
                if (retry(result, attempt)) break
                if (result.status != 201) throw FeedbackError(UPLOAD_ERROR)
                uploaded[image.id] = Uploaded(form.id, form.bindUntil)
            }
        }
        val ids = screenshots.map { image ->
            if (!usable(image)) throw FeedbackError(EXPIRED)
            uploaded.getValue(image.id).id
        }
        if (ids.distinct().size != ids.size) throw FeedbackError(FORM_ERROR)
        return ids
    }
}
