package com.feiwenchao.kidsprout

import android.app.Application
import android.content.ClipData
import android.content.Intent
import android.graphics.*
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.AtomicFile
import androidx.compose.runtime.*
import androidx.core.content.FileProvider
import androidx.core.content.edit
import androidx.core.net.toUri
import androidx.lifecycle.AndroidViewModel
import java.io.File
import java.nio.file.Files
import java.time.LocalDate
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlin.math.exp
import kotlin.math.sin

enum class Page(val label: String, val symbol: String, val shortLabel: String) {
    HOME("探索首页", "✦", "学习"),
    NUMBERS("数字乐园", "123", "数字"),
    PINYIN("拼音天地", "ā", "拼音"),
    ALPHABET("字母森林", "Aa", "字母"),
    DRAWING("小小画板", "✎", "画板"),
    GAMES("游戏大厅", "✧", "游戏"),
    PARENTS("家长说明", "♡", "家长");

    val bottomTab: Page get() = if (this in subjects) HOME else this

    companion object {
        val subjects = listOf(NUMBERS, PINYIN, ALPHABET)
        val sidebar = entries.filter { it != PARENTS }
    }
}

val Lesson.page: Page
    get() = when (this) {
        is Lesson.Number -> Page.NUMBERS
        is Lesson.Pinyin -> Page.PINYIN
        is Lesson.Letter -> Page.ALPHABET
    }

class AppState(application:Application):AndroidViewModel(application) {
    internal val reports = (application as SproutApplication).reports
    private val prefs=application.getSharedPreferences("sprout-native-v1",0)
    private val draftPath = File(application.filesDir, "drawing-v1.json")
    private val draftFile = AtomicFile(draftPath)
    private val writer=Executors.newSingleThreadExecutor()
    private val audioWriter=Executors.newSingleThreadExecutor()
    private val main=Handler(Looper.getMainLooper())
    var progress by mutableStateOf(ProgressCodec.decode(prefs.getString("progress","")?:""));private set
    private var currentPage by mutableStateOf(Page.HOME)
    var page:Page
        get()=currentPage
        set(value){if(currentPage!=value){stopSpeech();lessonDialog=null};currentPage=value}
    var lessonDialog by mutableStateOf<Lesson?>(null)
        private set
    var lastSubject by mutableStateOf(prefs.getString("last-learning-subject", null))
        private set
    var selectedGame by mutableStateOf<NativeGame?>(null);private set
    var session by mutableStateOf<ActivitySession?>(null);private set
    var gameRevision by mutableIntStateOf(0);private set
    var speechEpoch by mutableIntStateOf(0);private set
    var drawingRevision by mutableIntStateOf(0);private set
    var drawingStatus by mutableStateOf("画作自动保存在这台设备");private set
    var speechStatus by mutableStateOf("正在准备离线声音，文字和图形随时可用");private set
    var message by mutableStateOf<String?>(null)
    private var speaker:TextToSpeech?=null
    private var speechReady=false
    private var utteranceNumber=0
    private val speechCompletions=ConcurrentHashMap<String,()->Unit>()
    @Volatile private var audioTrack:AudioTrack?=null
    @Volatile private var audioGeneration=0
    private var drumCompletion:((Boolean)->Unit)?=null
    val curriculum=Curriculum.decode(application.assets.open("curriculum.json").bufferedReader().use{it.readText()})
    val learningPath by derivedStateOf { LearningPath(curriculum, progress) }
    val activities=ActivityLibrary.decode(application.assets.open("activities.json").bufferedReader().use{it.readText()})
    private val allowedGameIds=activities.games.map{it.id}.toSet()
    var recentGameIds by mutableStateOf(RecentGames.restore(prefs.getString("recent-games",null),allowedGameIds));private set
    private val draftRecovery = runCatching {
        if (!draftPath.exists() && !File(draftPath.path + ".bak").exists()) DrawingDocument()
        else DrawingCodec.decodeDocument(draftFile.readFully().toString(Charsets.UTF_8))
    }
    private var needsDraftBackup = draftRecovery.isFailure
    private val savedDrawing = draftRecovery.getOrDefault(DrawingDocument())
    val drawing=DrawingHistory(savedDrawing.strokes,savedDrawing.template,savedDrawing.paperWidth,savedDrawing.paperHeight)
    init {
        progress=progress.copy(visitDates=progress.visitDates+LocalDate.now().toString());saveProgress()
        if (needsDraftBackup) {
            drawingStatus = "草稿暂时无法读取，已打开空白画纸。保存新画前会备份原稿。"
            reports.client.record(Issue.DraftRead)
        }
        if(!drawing.canAdd)drawingStatus="画纸笔数已满，请先保存或清空后继续"
        speaker=TextToSpeech(application) { status ->
            speechReady=status==TextToSpeech.SUCCESS
            speechStatus=if(speechReady) "使用设备已安装的离线中文/英语声音" else "设备语音不可用，文字和图形照常使用"
            speaker?.setOnUtteranceProgressListener(object:UtteranceProgressListener(){
                override fun onStart(utteranceId:String?){}
                override fun onDone(utteranceId:String?){finishSpeech(utteranceId)}
                @Deprecated("Android callback") override fun onError(utteranceId:String?){finishSpeech(utteranceId)}
            })
        }
    }
    private fun saveProgress() {
        prefs.edit {
            putString("progress", ProgressCodec.encode(progress))
            putString("last-learning-subject", lastSubject)
        }
    }

    fun openLesson(lesson: Lesson) {
        val destination = lesson.page
        if (session?.completed == true) leaveGame()
        if (destination == page) stopSpeech() else page = destination
        lessonDialog = lesson
        progress = when (lesson) {
            is Lesson.Number -> progress.copy(lastNumber = lesson.value)
            is Lesson.Pinyin -> progress.copy(lastPinyin = lesson.lesson.id)
            is Lesson.Letter -> progress.copy(lastLetter = lesson.letter.id)
        }
        saveProgress()
    }

    fun closeLesson() {
        stopSpeech()
        lessonDialog = null
    }

    fun finishLesson(lesson: Lesson) {
        if (lesson != lessonDialog) return
        progress = when (lesson) {
            is Lesson.Number -> progress.copy(learned = progress.learned + lesson.value)
            is Lesson.Pinyin -> progress.copy(learnedPinyin = progress.learnedPinyin + lesson.lesson.id)
            is Lesson.Letter -> progress.copy(learnedLetters = progress.learnedLetters + lesson.letter.id)
        }
        lastSubject = lesson.subject
        saveProgress()
    }

    fun setSpeech(enabled:Boolean){progress=progress.copy(speech=enabled);saveProgress();if(!enabled)stopSpeech()}
    private fun finishSpeech(id:String?){id?.let{speechCompletions.remove(it)}?.let{callback->main.post{callback()}}}
    fun say(text:String,language:String="zh-CN",onFinished:(()->Unit)?=null):Boolean {
        if(!progress.speech || !speechReady)return false
        val tts=speaker?:return false
        val locale=Locale.forLanguageTag(language)
        val voices=tts.voices?.filter{it.locale.language==locale.language && !it.isNetworkConnectionRequired}.orEmpty()
        val preferred=listOf("xiaoxiao","xiaoyi","tingting","jenny","aria","samantha")
        val voice=voices.firstOrNull { v -> preferred.any{v.name.contains(it,true)} }?:voices.firstOrNull()
        if(voice==null){speechStatus="设备未安装${if(locale.language=="en")"英语" else "中文"}离线声音，可继续看图学习";return false}
        tts.voice=voice;tts.setSpeechRate(.88f);tts.setPitch(1f)
        speechCompletions.clear()
        val id="sprout-${++utteranceNumber}"
        if(onFinished!=null)speechCompletions[id]=onFinished
        return (tts.speak(text,TextToSpeech.QUEUE_FLUSH,null,id)==TextToSpeech.SUCCESS).also{if(!it)speechCompletions.remove(id)}
    }
    fun stopSpeech(){speechCompletions.clear();speaker?.stop();audioGeneration++;speechEpoch++;drumCompletion?.invoke(false);drumCompletion=null;runCatching{audioTrack?.pause();audioTrack?.flush()}}
    fun playDrums(count:Int,onFinished:(Boolean)->Unit={}) {
        if(!progress.speech){onFinished(false);return}
        val generation=++audioGeneration
        drumCompletion=onFinished
        audioWriter.execute {
            val rate=22050;val spacing=(rate*.6).toInt();val samples=ShortArray(spacing*count.coerceIn(1,10))
            repeat(count.coerceIn(1,10)) { beat ->
                repeat((rate*.22).toInt()) { i ->
                    val t=i.toDouble()/rate
                    samples[beat*spacing+i]=(sin(2*Math.PI*(95*t+12*(1-exp(-25*t))))*exp(-22*t)*26000).toInt().toShort()
                }
            }
            runCatching {
                if(generation!=audioGeneration)return@runCatching
                audioTrack?.release()
                val track=AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                    .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(samples.size*2).build()
                audioTrack=track;track.write(samples,0,samples.size)
                if(generation==audioGeneration){track.play();main.postDelayed({if(generation==audioGeneration){drumCompletion=null;onFinished(true)}},samples.size*1000L/rate)}
            }.onFailure{main.post{if(generation==audioGeneration){reports.client.record(Issue.DrumPlayback);message="声音暂时不可用，可以打开圆点提示继续数。";drumCompletion=null;onFinished(false)}}}
        }
    }
    fun startGame(game:NativeGame){
        if(game.id !in allowedGameIds)return
        recentGameIds=RecentGames.record(recentGameIds,game.id,allowedGameIds)
        prefs.edit{putString("recent-games",recentGameIds.joinToString("|"))}
        stopSpeech();selectedGame=game;session=ActivitySession(game.sets.random());gameRevision++;page=Page.GAMES
    }
    fun submit(values:List<String>):Boolean {val ok=session?.submit(values)==true;gameRevision++;return ok}
    fun completeInteraction() {
        val current = session ?: return
        if (!current.completeInteraction()) return
        if (current.current.mode == "trace") nextRound() else gameRevision++
    }
    fun nextRound() {
        val current = session ?: return
        if (!current.advance()) return
        if (current.claimReward()) {
            progress = progress.copy(stars = (progress.stars + 1).coerceAtMost(1_000_000))
            saveProgress()
        }
        gameRevision++
    }
    fun leaveGame(){stopSpeech();session=null;selectedGame=null;gameRevision++}
    fun addStroke(stroke:InkStroke){
        if(!drawing.canAdd){drawingStatus="画纸笔数已满，已有画作已保留";message="请家长先保存画作，或撤销、清空后继续画。";return}
        editDrawing{add(stroke)}
    }
    fun editDrawing(action:DrawingHistory.()->Unit){
        val before = drawing.strokes
        val previousTemplate = drawing.template
        val previousHeight = drawing.paperHeight
        drawing.action()
        if (drawing.strokes === before && drawing.template == previousTemplate && drawing.paperHeight == previousHeight) return
        val revision = ++drawingRevision
        val document=drawing.document()
        drawingStatus="正在保存画作…"
        writer.execute {
            val saved=runCatching {
                if (needsDraftBackup) {
                    val backup = Files.createTempFile(draftPath.parentFile!!.toPath(), "drawing-unreadable-", ".json").toFile()
                    try {
                        draftFile.openRead().use { source ->
                            backup.outputStream().use { destination ->
                                source.copyTo(destination)
                                destination.fd.sync()
                            }
                        }
                        needsDraftBackup = false
                    } catch (error: Exception) {
                        backup.delete()
                        throw error
                    }
                }
                val bytes = DrawingCodec.encodeDocument(document).toByteArray(Charsets.UTF_8)
                val stream = draftFile.startWrite()
                try {
                    stream.write(bytes)
                    draftFile.finishWrite(stream)
                } catch (error: Exception) {
                    draftFile.failWrite(stream)
                    throw error
                }
            }
            main.post {
                if (revision == drawingRevision) {
                    if (saved.isFailure) reports.client.record(Issue.DraftWrite)
                    drawingStatus = if (saved.isSuccess) "画作已自动保存" else "保存失败，请稍后重试或保存 PNG"
                }
            }
        }
    }
    fun shareDrawing(){
        val document=drawing.document()
        writer.execute {
            val result=runCatching {
                val application = getApplication<Application>()
                val cache = File(application.cacheDir, "artwork")
                Files.createDirectories(cache.toPath())
                val expiredBefore = System.currentTimeMillis() - TimeUnit.DAYS.toMillis(7)
                cache.listFiles()?.filter { it.lastModified() in 1 until expiredBefore }?.forEach { it.deleteRecursively() }
                val export = Files.createTempDirectory(cache.toPath(), "export-").toFile()
                try {
                    val file = File(export, "萌呀小画家.png")
                    val bitmap = renderDrawing(application, document, curriculum)
                    try {
                        file.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
                    } finally {
                        bitmap.recycle()
                    }
                    FileProvider.getUriForFile(application, "${application.packageName}.files", file)
                } catch (error: Exception) {
                    export.deleteRecursively()
                    throw error
                }
            }
            main.post {
                result.onSuccess{uri ->
                    val send=Intent(Intent.ACTION_SEND).apply{type="image/png";putExtra(Intent.EXTRA_STREAM,uri);clipData=ClipData.newRawUri("萌呀画作",uri);addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)}
                    runCatching{getApplication<Application>().startActivity(Intent.createChooser(send,"保存或分享萌呀画作").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))}.onFailure{message="当前没有可用的分享应用"}
                }.onFailure{reports.client.record(Issue.ImageExport);message="图片生成失败，请稍后重试"}
            }
        }
    }
    fun emailAuthor(){runCatching{getApplication<Application>().startActivity(Intent(Intent.ACTION_SENDTO,"mailto:service@feiwenchao.com".toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))}.onFailure{message="设备未安装邮件应用，邮箱：service@feiwenchao.com"}}
    override fun onCleared(){audioGeneration++;speechCompletions.clear();drumCompletion=null;speaker?.stop();speaker?.shutdown();runCatching{audioTrack?.release()};writer.shutdown();audioWriter.shutdown();super.onCleared()}
}
