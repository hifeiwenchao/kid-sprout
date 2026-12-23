@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package com.feiwenchao.kidsprout

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.viewmodel.compose.viewModel

class MainActivity:ComponentActivity(){
    private var model:AppState?=null
    override fun onCreate(savedInstanceState:Bundle?){super.onCreate(savedInstanceState);enableEdgeToEdge();setContent{SproutTheme{val vm:AppState=viewModel();model=vm;SproutApp(vm)}}}
    override fun onStop(){super.onStop();model?.stopSpeech()}
}

@Composable fun SproutApp(vm:AppState){
    LaunchedEffect(vm) { vm.reports.start() }
    if (vm.reports.client.shouldPromptCrashChoice) CrashReportChoice(vm.reports)
    var author by remember{mutableStateOf(false)}
    var feedback by remember { mutableStateOf(false) }
    var showAchievements by remember{mutableStateOf(false)}
    var fullDrawing by remember{mutableStateOf(false)}
    BackHandler(vm.session!=null && vm.page==Page.GAMES){vm.leaveGame()}
    BackHandler(fullDrawing){fullDrawing=false}
    Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background){
        BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding()){
            val wide=maxWidth>=800.dp && maxHeight>=480.dp
            val short = maxHeight < 440.dp
            val compactHeader = maxWidth < 480.dp || short
            val showSubjects = !wide && vm.page in Page.subjects
            BackHandler(enabled = showSubjects && vm.lessonDialog == null) { vm.page = Page.HOME }
            Row(Modifier.fillMaxSize()){
                if(wide && !fullDrawing) Column(Modifier.width(218.dp).fillMaxHeight().background(MaterialTheme.colorScheme.surface).padding(18.dp).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
                    Text("🌱  萌呀启蒙",fontSize=23.sp,fontWeight=FontWeight.Bold,color=MaterialTheme.colorScheme.primary,modifier=Modifier.padding(vertical=20.dp))
                    Text("KID SPROUT · 快乐长大",style=MaterialTheme.typography.labelSmall)
                    Spacer(Modifier.height(12.dp));Text("学习地图",style=MaterialTheme.typography.labelMedium)
                    Page.sidebar.forEach{destination ->
                        Surface(onClick={vm.page=destination},modifier=Modifier.semantics{selected=vm.page==destination},shape=RoundedCornerShape(12.dp),color=if(vm.page==destination)MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surface){
                            Row(Modifier.fillMaxWidth().padding(14.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                                Text(destination.symbol,Modifier.width(28.dp),fontSize=23.sp,color=MaterialTheme.colorScheme.primary);Text(destination.label,fontWeight=if(vm.page==destination)FontWeight.Bold else FontWeight.Normal)
                            }
                        }
                    }
                    Spacer(Modifier.height(22.dp));Panel{Text("每一点好奇\n都会长大",fontWeight=FontWeight.Bold,fontSize=19.sp);Text("已收获 ${vm.progress.stars} 颗小星星",style=MaterialTheme.typography.bodySmall)}
                    TextButton(onClick={vm.page=Page.PARENTS}){Text("♡  家长陪伴说明")}
                    TextButton(onClick={author=true}){Text("关于作者 ↗")}
                }
                Column(Modifier.weight(1f)){
                    if(!fullDrawing) Row(Modifier.fillMaxWidth().padding(horizontal=if(compactHeader) 8.dp else 20.dp,vertical=6.dp),verticalAlignment=Alignment.CenterVertically){
                        if (showSubjects) {
                            IconButton(onClick = { vm.page = Page.HOME }) {
                                Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回学习首页")
                            }
                        }
                        val title = when {
                            wide -> "萌呀启蒙  /  ${vm.page.label}"
                            vm.page == Page.HOME -> "萌呀启蒙"
                            else -> vm.page.label
                        }
                        Text(title, Modifier.weight(1f).padding(start = if (wide || showSubjects) 0.dp else 8.dp),
                            style = if (wide) MaterialTheme.typography.labelMedium else MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if(compactHeader) IconButton(onClick={showAchievements=true}){
                            Icon(Icons.Default.Stars,"我的成就，已收获 ${vm.progress.stars} 颗星星")
                        } else TextButton(onClick={showAchievements=true}){
                            Text("✦ ${vm.progress.stars} · 成就",maxLines=1,overflow=TextOverflow.Ellipsis)
                        }
                        IconButton(onClick={vm.setSpeech(!vm.progress.speech)}){Icon(if(vm.progress.speech)Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,if(vm.progress.speech)"关闭点读" else "开启点读")}
                        IconButton(onClick={vm.page=Page.PARENTS}){Icon(Icons.Default.FamilyRestroom,"家长说明")}
                    }
                    if (showSubjects) SubjectSwitcher(vm.page) { vm.page = it }
                    Box(Modifier.weight(1f).fillMaxWidth(),contentAlignment=Alignment.TopCenter){
                        Box(Modifier.widthIn(max=1360.dp).fillMaxSize()){
                            when(vm.page){
                                Page.HOME->HomePage(vm, compact = !wide)
                                Page.NUMBERS->NumbersPage(vm)
                                Page.PINYIN->PinyinPage(vm)
                                Page.ALPHABET->AlphabetPage(vm)
                                Page.GAMES->if(vm.session!=null)GamePlayer(vm) else GameLibrary(vm)
                                Page.DRAWING -> DrawingWorkspace(vm, fullDrawing, { fullDrawing = !fullDrawing }, vm::shareDrawing)
                                Page.PARENTS -> ParentsPage(vm, author = { author = true }, feedback = { feedback = true })
                            }
                        }
                    }
                    if (!wide && !fullDrawing) {
                        BottomNavigation(vm.page.bottomTab, short) { vm.page = it }
                    }
                }
            }
        }
    }
    vm.lessonDialog?.let { CourseDialog(vm, it) }
    if(showAchievements)AchievementsDialog(vm){showAchievements=false}
    if(author && !feedback)AlertDialog(onDismissRequest={author=false},title={Text("关于作者")},text={Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(14.dp)){
        Text("萌呀启蒙，最初是我为自家娃制作的小小学习空间。希望用温柔的画面和轻松的小游戏，让孩子在家长陪伴下保留好奇、快乐探索。")
        Text("欢迎提出建议，或反馈使用中遇到的问题。")
        OutlinedButton(onClick = { feedback = true }) { Text("意见反馈") }
    }},confirmButton={TextButton(onClick={author=false}){Text("回到学习")}})
    if (feedback) FeedbackDialog { feedback = false }
    vm.message?.let{message ->AlertDialog(onDismissRequest={vm.message=null},title={Text("温馨提示")},text={Text(message)},confirmButton={TextButton(onClick={vm.message=null}){Text("知道了")}})}
}
@Composable private fun SubjectSwitcher(current: Page, select: (Page) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Page.subjects.forEach { subject ->
            val selected = current == subject
            val accent = subject.accent()
            Box(
                Modifier.weight(1f).clip(RoundedCornerShape(14.dp))
                    .background(if (selected) accent else accent.copy(alpha = 0.1f))
                    .selectable(selected, role = Role.Tab) { select(subject) }
                    .heightIn(min = 48.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(subject.shortLabel, fontWeight = FontWeight.Bold,
                    color = if (selected) MaterialTheme.colorScheme.surface else accent)
            }
        }
    }
}

private val bottomTabs = listOf(
    Page.HOME to Icons.AutoMirrored.Filled.MenuBook,
    Page.DRAWING to Icons.Default.Palette,
    Page.GAMES to Icons.Default.SportsEsports
)

@Composable private fun BottomNavigation(current: Page, short: Boolean, select: (Page) -> Unit) {
    Surface(color = MaterialTheme.colorScheme.surface, shadowElevation = 3.dp) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 5.dp).selectableGroup(),
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            bottomTabs.forEach { (page, icon) ->
                val selected = current == page
                val colors = MaterialTheme.colorScheme
                val tint = if (selected) colors.primary else colors.onSurfaceVariant
                val content: @Composable () -> Unit = {
                    Icon(icon, contentDescription = null, tint = tint)
                    Text(page.shortLabel, color = tint, style = MaterialTheme.typography.labelLarge,
                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium)
                }
                val target = Modifier.weight(1f).clip(RoundedCornerShape(16.dp))
                    .background(if (selected) colors.secondaryContainer else colors.surface)
                    .selectable(selected, role = Role.Tab) { select(page) }
                if (short) {
                    Row(target.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) { content() }
                } else {
                    Column(target.heightIn(min = 60.dp), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) { content() }
                }
            }
        }
    }
}

@Composable private fun CrashReportChoice(reports: AndroidReports) {
    AlertDialog(
        onDismissRequest = { reports.setCrashReportsEnabled(false) },
        properties = DialogProperties(dismissOnClickOutside = false),
        containerColor = MaterialTheme.colorScheme.surface,
        title = { Text("发现待发送的异常日志") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("是否允许发送？", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
                Text("启动统计默认自动发送。只有您允许后，异常日志才会通过 HTTPS 发送。")
                if (reports.client.storageFailure) {
                    Text("未能保存选择，请重试。", color = MaterialTheme.colorScheme.error)
                }
            }
        },
        confirmButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { reports.setCrashReportsEnabled(false) }, modifier = Modifier.weight(1f)) { Text("暂不发送") }
                Button(onClick = { reports.setCrashReportsEnabled(true) }, modifier = Modifier.weight(1f)) { Text("允许发送") }
            }
        }
    )
}
