package com.feiwenchao.kidsprout

import android.content.ClipData
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddPhotoAlternate
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun FeedbackDialog(onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    val resolver = LocalContext.current.contentResolver
    val submission = remember { FeedbackSubmission() }
    var draft by remember { mutableStateOf(FeedbackDraft()) }
    var operation by remember { mutableStateOf<Job?>(null) }
    var loading by remember { mutableStateOf(false) }
    var imageError by remember { mutableStateOf<String?>(null) }
    var confirmClose by remember { mutableStateOf(false) }
    val busy = loading || submission.progress != null
    val locked = busy || submission.awaitingReceipt || submission.conflicted

    fun close() {
        when {
            busy -> operation?.cancel()
            submission.awaitingReceipt && !submission.conflicted -> confirmClose = true
            else -> onClose()
        }
    }

    fun add(uris: List<Uri>) {
        if (locked || uris.isEmpty()) return
        if (draft.screenshots.size + uris.size > 3) {
            imageError = "最多可添加 3 张截图。"
            return
        }
        imageError = null
        loading = true
        operation = scope.launch {
            try {
                val screenshots = uris.map { uri -> withContext(Dispatchers.IO) { prepareScreenshot(resolver, uri) } }
                draft = draft.copy(screenshots = draft.screenshots + screenshots)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                imageError = "未能添加截图，请选择 32 MB 以内的静态 PNG、JPEG 或 WebP 图片。"
            } finally {
                loading = false
            }
        }
    }

    val multiple = rememberLauncherForActivityResult(PickMultipleVisualMedia(maxOf(2, 3 - draft.screenshots.size))) { add(it) }
    val single = rememberLauncherForActivityResult(PickVisualMedia()) { add(listOfNotNull(it)) }
    Dialog(
        onDismissRequest = ::close,
        properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false, decorFitsSystemWindows = false)
    ) {
        val focus = LocalFocusManager.current
        Surface(
            modifier = Modifier.safeDrawingPadding().imePadding().padding(horizontal = 12.dp, vertical = 8.dp)
                .widthIn(max = 560.dp).fillMaxWidth(),
            shape = RoundedCornerShape(24.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("意见反馈", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    TextButton(onClick = ::close) { Text(if (busy) "停止" else "关闭") }
                }
                val receipt = submission.receipt
                if (receipt != null) {
                    FeedbackReceipt(receipt, onClose)
                } else {
                    Column(
                        Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        FeedbackForm(
                            draft = draft,
                            enabled = !locked,
                            imageError = imageError,
                            onChange = {
                                if (it.screenshots != draft.screenshots) imageError = null
                                draft = it
                            },
                            onPick = {
                                focus.clearFocus()
                                val request = PickVisualMediaRequest(PickVisualMedia.ImageOnly)
                                if (draft.screenshots.size == 2) single.launch(request) else multiple.launch(request)
                            }
                        )
                    }
                    val error = draft.validationError?.takeIf {
                        !locked && (draft.content.isNotEmpty() || draft.email.isNotEmpty())
                    } ?: submission.failure
                    if (busy) {
                        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally)) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                            Text(submission.progress ?: "正在处理截图…")
                        }
                    } else {
                        if (error != null) {
                            Text(error, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall,
                                modifier = Modifier.padding(vertical = 4.dp))
                        }
                        if (!submission.conflicted) {
                            PrimaryButton(
                                if (submission.awaitingReceipt) "重试获取回执" else "提交反馈",
                                onClick = {
                                    focus.clearFocus()
                                    if (operation?.isActive != true) operation = scope.launch { submission.submit(draft) }
                                },
                                modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
                                enabled = submission.awaitingReceipt || draft.validationError == null
                            )
                        }
                    }
                }
            }
        }
    }
    if (confirmClose) {
        AlertDialog(
            onDismissRequest = { confirmClose = false },
            text = { Text("提交结果尚未确认，关闭后将无法在这里重试获取回执。") },
            confirmButton = { TextButton(onClick = onClose) { Text("关闭反馈") } },
            dismissButton = { TextButton(onClick = { confirmClose = false }) { Text("返回") } }
        )
    }
}

@Composable
private fun FeedbackForm(
    draft: FeedbackDraft,
    enabled: Boolean,
    imageError: String?,
    onChange: (FeedbackDraft) -> Unit,
    onPick: () -> Unit
) {
    var preview by remember { mutableStateOf<FeedbackScreenshot?>(null) }
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        FeedbackCategory.entries.forEachIndexed { index, category ->
            SegmentedButton(
                selected = category == draft.category,
                enabled = enabled,
                onClick = { onChange(draft.copy(category = category)) },
                shape = SegmentedButtonDefaults.itemShape(index, FeedbackCategory.entries.size)
            ) { Text(category.title) }
        }
    }
    OutlinedTextField(
        value = draft.content,
        onValueChange = { onChange(draft.copy(content = it)) },
        modifier = Modifier.fillMaxWidth(),
        enabled = enabled,
        label = { Text("反馈内容") },
        placeholder = { Text("请描述遇到的问题或建议，也可以只发截图") },
        minLines = 4,
        maxLines = 8,
        isError = draft.characterCount > 2000,
        supportingText = {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("文字或截图至少一项", Modifier.weight(1f))
                Text(draft.characterCount.toString() + " / 2000")
            }
        },
        shape = RoundedCornerShape(14.dp)
    )
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("截图  " + draft.screenshots.size + " / 3", Modifier.weight(1f), fontWeight = FontWeight.Bold)
            if (draft.screenshots.size < 3) {
                TextButton(onClick = onPick, enabled = enabled) {
                    Icon(Icons.Default.AddPhotoAlternate, null)
                    Spacer(Modifier.width(6.dp))
                    Text("添加截图")
                }
            }
        }
        if (draft.screenshots.isNotEmpty()) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                draft.screenshots.forEach { screenshot ->
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        ScreenshotImage(screenshot, thumbnail = true,
                            modifier = Modifier.fillMaxWidth().height(80.dp).clickable { preview = screenshot })
                        TextButton(onClick = { onChange(draft.copy(screenshots = draft.screenshots - screenshot)) },
                            enabled = enabled) { Text("移除") }
                    }
                }
            }
        }
        if (imageError != null) Text(imageError, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
        Text("请由家长提交，先遮住孩子的面孔、姓名等隐私信息。截图发布后，任何持有链接的人都能查看。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    OutlinedTextField(
        value = draft.email,
        onValueChange = { onChange(draft.copy(email = it)) },
        modifier = Modifier.fillMaxWidth(),
        enabled = enabled,
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
        label = { Text("联系邮箱（选填）") },
        placeholder = { Text("方便我们就此反馈联系您") },
        shape = RoundedCornerShape(14.dp)
    )
    Text("反馈及截图保留 90 天。正文、邮箱和原图仅供开发者处理反馈。",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    preview?.let { screenshot ->
        Dialog(onDismissRequest = { preview = null }) {
            Surface(shape = RoundedCornerShape(16.dp)) {
                Column(Modifier.padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    ScreenshotImage(screenshot, thumbnail = false, modifier = Modifier.weight(1f, fill = false))
                    TextButton(onClick = { preview = null }) { Text("完成") }
                }
            }
        }
    }
}

@Composable
private fun ScreenshotImage(screenshot: FeedbackScreenshot, thumbnail: Boolean, modifier: Modifier) {
    val image by produceState<ImageBitmap?>(null, screenshot, thumbnail) {
        value = withContext(Dispatchers.Default) {
            val options = BitmapFactory.Options().apply { inSampleSize = if (thumbnail) 4 else 1 }
            BitmapFactory.decodeByteArray(screenshot.jpeg, 0, screenshot.jpeg.size, options)?.asImageBitmap()
        }
    }
    image?.let { Image(it, "预览截图", modifier) }
}

@Composable
private fun FeedbackReceipt(id: String, onClose: () -> Unit) {
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    var copied by remember { mutableStateOf(false) }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Default.CheckCircle, null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.primary)
        Text("已收到您的反馈", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        Text("感谢您帮助我们改进萌呀。")
        Panel {
            Text("回执编号", fontWeight = FontWeight.Bold)
            SelectionContainer { Text(id) }
            TextButton(onClick = {
                scope.launch {
                    clipboard.setClipEntry(ClipEntry(ClipData.newPlainText("回执编号", id)))
                    copied = true
                }
            }) { Text(if (copied) "已复制" else "复制编号") }
        }
        PrimaryButton("完成", onClose, Modifier.fillMaxWidth())
    }
}
