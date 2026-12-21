@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package com.feiwenchao.kidsprout

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable fun HomePage(vm:AppState){
    val path = vm.learningPath
    val recommended = path.homeRecommendation(vm.lastSubject)
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(22.dp),verticalArrangement=Arrangement.spacedBy(22.dp)){
        item {
            Text("今天，也有新发现 ✦", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        }
        item {
            Panel {
                PrimaryButton(recommended.actionLabel, { vm.openLesson(recommended.lesson) }, Modifier.fillMaxWidth())
                path.steps.forEach { step ->
                    val lesson = step.lesson
                    val detail = when (lesson) {
                        is Lesson.Number -> lesson.title
                        is Lesson.Pinyin -> "第 ${lesson.lesson.number} 课  ${lesson.lesson.title}"
                        is Lesson.Letter -> "${lesson.letter.uppercase}${lesson.letter.lowercase}  ${lesson.letter.word}"
                    }
                    val label = if (step.mode == LearningStep.Mode.REVIEW) "复习 · $detail" else detail
                    ContinueRow(subjectNames.getValue(lesson.subject), label) { vm.openLesson(lesson) }
                }
            }
        }
        item{SectionTitle("选择一个学习空间","三片小天地，装满新的好奇心")}
        item{BoxWithConstraints{
            val columns=if(maxWidth>=700.dp)3 else 1
            val cardWidth=(maxWidth-12.dp*(columns-1))/columns
            FlowRow(maxItemsInEachRow=columns,horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
                listOf(Triple(Page.NUMBERS,"1 2 3","从 1 数到 10，再认识 0"),Triple(Page.PINYIN,"a o e","听听声音，慢慢拼读"),Triple(Page.ALPHABET,"Aa Bb Cc","认识字母，发现新单词")).forEachIndexed{index,(page,art,note)->
                    OutlinedCard(onClick={vm.page=page},modifier=Modifier.width(cardWidth),shape=androidx.compose.foundation.shape.RoundedCornerShape(20.dp),colors=CardDefaults.outlinedCardColors(containerColor=MaterialTheme.colorScheme.surface)){
                        Column(Modifier.padding(20.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
                            Text("0${index+1}  ·  ${page.label}",style=MaterialTheme.typography.labelMedium,color=MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(page.label,style=MaterialTheme.typography.headlineSmall,fontWeight=FontWeight.Bold)
                            Text(note,style=MaterialTheme.typography.bodyMedium)
                            Text(art,fontSize=39.sp,color=MaterialTheme.colorScheme.primary,fontWeight=FontWeight.Bold)
                            val learned=when(page){Page.NUMBERS->vm.progress.learned.size;Page.PINYIN->vm.progress.learnedPinyin.size;else->vm.progress.learnedLetters.size}
                            val total=when(page){Page.NUMBERS->11;Page.PINYIN->14;else->26}
                            LinearProgressIndicator(progress={learned.toFloat()/total},modifier=Modifier.fillMaxWidth())
                            Text("已认识 $learned / $total  ·  20 个小游戏  →",style=MaterialTheme.typography.labelMedium)
                        }
                    }
                }
            }
        }}
        item{Panel(tint=MaterialTheme.colorScheme.secondaryContainer){
            BoxWithConstraints { val showArt=maxWidth>=520.dp
            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(14.dp)){
                    Text("小小的探索，大大的世界",style=MaterialTheme.typography.headlineSmall,fontWeight=FontWeight.Bold)
                    Text("认识数字，拼读声音，和字母一起发现新朋友。",lineHeight=26.sp)
                }
                if(showArt) Illustration("number_garden",Modifier.widthIn(max=220.dp).weight(.7f).height(165.dp),null)
            }}
        }}
        item{SectionTitle("玩一会儿，也学一点","在小游戏里收获快乐和小星星")}
        item{FlowRow(horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
            listOf("numbers-count","pinyin-listen","alphabet-match").mapNotNull{id->vm.activities.games.find{it.id==id}}.forEach{game->GameCard(game,Modifier.fillMaxWidth()){vm.startGame(game)}}
        }}
        item{Panel(tint=MaterialTheme.colorScheme.secondaryContainer){Text("✎  把今天的想象，画下来",style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold);Text("拿起画笔涂一涂，也可以描描数字和大小写字母。")
            PrimaryButton("打开小小画板 →",{vm.page=Page.DRAWING})}}
        item{Text("🌱 免费 · 离线可用 · 无广告\n建议家长陪伴，探索一会儿，也别忘了休息。",style=MaterialTheme.typography.bodySmall,lineHeight=23.sp)}
    }
}
@Composable private fun ContinueRow(title:String,lesson:String,onClick:()->Unit){OutlinedButton(onClick,modifier=Modifier.fillMaxWidth().heightIn(min=64.dp),shape=androidx.compose.foundation.shape.RoundedCornerShape(13.dp)){Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){Text(title,fontWeight=FontWeight.Bold);Text(lesson,style=MaterialTheme.typography.bodyMedium)};Text("→")}}
@Composable fun ParentsPage(vm: AppState, author: () -> Unit){LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(24.dp),verticalArrangement=Arrangement.spacedBy(20.dp)){
    item{PageTitle("家长区 · 陪伴是最好的启蒙","陪孩子，一点点长大","不急着学会，先享受发现的快乐。")}
    item{Panel{SectionTitle("学习小记录");Text("数字 ${vm.progress.learned.size}/11 · 拼音 ${vm.progress.learnedPinyin.size}/14 课 · 字母 ${vm.progress.learnedLetters.size}/26");Text("游戏通关 ${vm.progress.stars} 次 · 来探索过 ${vm.progress.visitDates.size} 天");Text("课程完成与游戏奖励分别保存。学习记录和画作仅保存在当前安装，卸载后会移除；没有账号、广告或内购。",lineHeight=25.sp)}}
    item { DiagnosticsPanel(vm.reports) }
    item{Panel{Row(verticalAlignment=Alignment.CenterVertically){Text("中英文点读",Modifier.weight(1f),fontWeight=FontWeight.Bold);Switch(vm.progress.speech,{vm.setSpeech(it)})};Text(vm.speechStatus);Text("拼音使用合成语音播放例字读音参考，不等同于标准拼音音素录音。声母轻短音请配合老师或家长示范。字母名和单词使用英语声音。",lineHeight=25.sp)}}
    item{Panel{SectionTitle("轻松学，慢慢长大");Text("低龄孩子可以先认识数字与字母，拼音按入学准备情况循序渐进。答错可以再试，不扣分；描画不自动判断字形，也不额外累计奖励。",lineHeight=25.sp);Text("记忆小剧场播放后自动停下，支持重播；系统关闭动画时展示静态图。请在纸上继续练写，注意休息。",lineHeight=25.sp)}}
    item{PrimaryButton("关于作者",author)}
}}

@Composable private fun DiagnosticsPanel(reports: AndroidReports) {
    val client = reports.client
    Panel {
        SectionTitle("帮助改进萌呀")
        Text("本机会记住您的选择。可随时关闭，不影响学习。", lineHeight = 24.sp)
        ReportingSwitch(client.reportsEnabled, reports::setReportsEnabled)
        if (client.storageFailure) Text("本机未能保存设置或日志，请检查存储空间。", color = MaterialTheme.colorScheme.error)
    }
}

@Composable internal fun ReportingSwitch(enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(enabled, role = Role.Switch, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically) {
        Text("启动统计与异常日志", Modifier.weight(1f), fontWeight = FontWeight.Bold)
        Switch(enabled, onCheckedChange = null)
    }
    Text("开启后，每次成功启动会发送一条记录；出现故障时会发送错误类别和严重程度，帮助我们了解使用情况、修复问题。")
    Text("数据发往开发者的 www.feiwenchao.com，包含随机安装和事件编号、应用标识、版本、系统类型和时间，不含学习记录或画作。异常日志在本机最多暂存 7 天，关闭后清除待发记录。服务器保留明细 30 天，长期保留安装记录、每日活跃和故障汇总。",
        style = MaterialTheme.typography.bodySmall, lineHeight = 21.sp)
}
