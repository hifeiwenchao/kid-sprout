@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package com.feiwenchao.kidsprout

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

@Composable fun NumbersPage(vm:AppState){
    var song by remember{mutableStateOf(false)}
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(22.dp),verticalArrangement=Arrangement.spacedBy(20.dp)){
        item { PageTitle("认识数字", "从 1 数到 10，再认识 0。") }
        item{OutlinedButton(onClick={song=true}){Text("♫ 听首数字儿歌")}}
        item{NumberCatalog(vm)}
        item{Text("已认识 ${vm.progress.learned.size} / 11 个数字朋友",color=MaterialTheme.colorScheme.primary)}
        item{SubjectGames(vm,"numbers")}
    }
    if(song)LessonDialog("数字朋友歌",{vm.stopSpeech();song=false}){LazyColumn{item{NumberRhyme(vm)}}}
}
@Composable private fun NumberCatalog(vm:AppState){BoxWithConstraints{
    val columns=if(maxWidth>=840.dp)4 else if(maxWidth>=560.dp)3 else 2
    Column(verticalArrangement=Arrangement.spacedBy(12.dp)){
        vm.curriculum.numbersInTeachingOrder.chunked(columns).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(12.dp)){
            row.forEach{n->OutlinedCard(onClick={vm.openLesson(Lesson.Number(n.value))},modifier=Modifier.weight(1f),shape=RoundedCornerShape(20.dp),colors=CardDefaults.outlinedCardColors(containerColor=MaterialTheme.colorScheme.surface)){
                Column(Modifier.fillMaxWidth().padding(14.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(7.dp)){
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(n.name, style = MaterialTheme.typography.labelLarge)
                        if (n.value in vm.progress.learned) {
                            Text("✓", Modifier.semantics { contentDescription = "已认识" }, color = MaterialTheme.colorScheme.primary)
                        }
                    }
                    Text(n.value.toString(),fontSize=68.sp,fontWeight=FontWeight.Bold,color=MaterialTheme.colorScheme.primary)
                    if(n.value==0)Illustration("empty_basket",Modifier.height(47.dp).fillMaxWidth(),"空篮子，一个也没有")
                    else FlowRow(Modifier.heightIn(min=47.dp),horizontalArrangement=Arrangement.Center,verticalArrangement=Arrangement.spacedBy(2.dp)){repeat(n.value){Illustration(n.motifAsset,Modifier.size(22.dp),null)}}
                }
            }}
            repeat(columns-row.size){Spacer(Modifier.weight(1f))}
        }}
    }
}}
@Composable private fun NumberDetails(vm: AppState, current: Lesson.Number, review: () -> Unit) {
    val number = current.value
    val lessons = vm.curriculum.numbersInTeachingOrder
    val index = lessons.indexOfFirst { it.value == number }
    val lesson = lessons[index]
    var touched by remember(number){mutableStateOf<List<Int>>(emptyList())};var zeroApple by remember(number){mutableStateOf(false)}
    LazyColumn(verticalArrangement=Arrangement.spacedBy(18.dp)){
        item{Panel{
            FlowRow(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(8.dp),itemVerticalAlignment=Alignment.CenterVertically){Text("$number",fontSize=86.sp,fontWeight=FontWeight.Bold,color=MaterialTheme.colorScheme.primary,modifier=Modifier.widthIn(min=100.dp));Text(lesson.name,fontSize=33.sp);SpeechButton(vm,"♫ 点读",lesson.name)}
            if(number==0){
                Box(Modifier.fillMaxWidth().height(130.dp), contentAlignment = Alignment.Center) {
                    Illustration("empty_basket", Modifier.fillMaxSize(), if (zeroApple) "篮子里有 1 个苹果" else "空篮子")
                    if (zeroApple) Illustration("number_motif_0", Modifier.offset(y = (-6).dp).size(52.dp), null)
                }
                Text(if(zeroApple)"篮子里有 1 个苹果。拿走它，再看看还剩几个？" else "一个苹果也没有啦！一个也没有，可以用 0 表示。")
                PrimaryButton(if(zeroApple)"拿走苹果" else "放入 1 个苹果",{zeroApple=!zeroApple;vm.say(if(zeroApple)"一个苹果" else "一个也没有，零")})
            }else{
                Text("点点${lesson.fruit}，一起数到 $number：",fontWeight=FontWeight.Bold)
                FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
                    repeat(number){i->Column(Modifier.width(54.dp).clickable{if(i !in touched){touched=touched+i;vm.say(touched.size.toString())}},horizontalAlignment=Alignment.CenterHorizontally){
                        Illustration(lesson.motifAsset,Modifier.size(50.dp),"第${i+1}${lesson.unit}${lesson.fruit}${if(i in touched)"，已数过" else ""}")
                        Text(if(i in touched)"${touched.indexOf(i)+1} ✓" else "·",fontSize=13.sp)
                    }}
                }
                Text("已数 ${touched.size} / $number ${lesson.unit}",color=MaterialTheme.colorScheme.primary)
            }
            LessonActions(vm, current, number in vm.progress.learned, "我认识这个数字啦", review,
                previous = lessons.getOrNull(index - 1)?.let { Lesson.Number(it.value) },
                next = lessons.getOrNull(index + 1)?.let { Lesson.Number(it.value) })
        }}
        item{MemorySceneView(vm,"numbers",number.toString())}
        item{LessonTracing(vm,"numbers:$number")}
    }
}
@Composable fun PinyinPage(vm:AppState){
    val data=vm.curriculum.pinyin
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(22.dp),verticalArrangement=Arrangement.spacedBy(20.dp)){
        item { PageTitle("认识拼音") }
        item{Text("已完成 ${vm.progress.learnedPinyin.size} / 14 课",color=MaterialTheme.colorScheme.primary)}
        item{Column(verticalArrangement=Arrangement.spacedBy(12.dp)){
            data.lessons.forEach{lesson->OutlinedCard(onClick={vm.openLesson(Lesson.Pinyin(lesson))},shape=RoundedCornerShape(18.dp),colors=CardDefaults.outlinedCardColors(containerColor=MaterialTheme.colorScheme.surface)){
                Row(Modifier.fillMaxWidth().padding(18.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(16.dp)){
                    Text("第 ${lesson.number} 课", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.secondary)
                    Text(lesson.title, Modifier.weight(1f), fontSize = 25.sp, fontWeight = FontWeight.Bold)
                    if (lesson.id in vm.progress.learnedPinyin) {
                        Text("✓", Modifier.semantics { contentDescription = "已学过" }, fontSize = 23.sp, color = MaterialTheme.colorScheme.primary)
                    } else {
                        Text("›", fontSize = 23.sp, color = MaterialTheme.colorScheme.secondary)
                    }
                }
            }}
        }}
        item{Panel{SectionTitle("四声小滑梯","一声平，二声扬，三声拐弯，四声降。")
            data.tones.forEach{tone->ToneScene(vm,tone)}
        }}
        item{Panel{SectionTitle("23 个声母 · 24 个韵母")
            listOf("initial" to "声母","final" to "韵母").forEach{(kind,label)->Text(label,fontWeight=FontWeight.Bold);FlowRow(horizontalArrangement=Arrangement.spacedBy(7.dp),verticalArrangement=Arrangement.spacedBy(7.dp)){
                data.items.filter { it.kind == kind }.forEach { item ->
                    val lesson = data.lessons.first { item.symbol in it.symbols }
                    FilterChip(false, { vm.openLesson(Lesson.Pinyin(lesson, item.symbol)) },
                        label = { Text(item.symbol, fontSize = 22.sp) })
                }
            }}
        }}
        item {
            var expanded by rememberSaveable { mutableStateOf(false) }
            Panel {
                TextButton(onClick = { expanded = !expanded }, modifier = Modifier.fillMaxWidth()) {
                    Text(if (expanded) "收起课次与读音说明" else "查看课次与读音说明")
                }
                if (expanded) {
                    Text("按${data.edition}的课次编排。口型、例字和游戏为自主制作。")
                    Text("拼音例字由系统合成，仅供参考。声母轻短音请家长或老师示范。")
                    data.sources.forEach { source ->
                        Text("${source.title}\n${source.url}\n${source.note}", style = MaterialTheme.typography.bodyMedium, lineHeight = 23.sp)
                    }
                }
            }
        }
        item{SubjectGames(vm,"pinyin")}
    }
}
@Composable private fun PinyinDetails(vm: AppState, current: Lesson.Pinyin, review: () -> Unit) {
    val data = vm.curriculum.pinyin
    val lesson = current.lesson
    var selected by rememberSaveable { mutableStateOf(current.initialSymbol) }
    val pinyin = data.items.first { it.symbol == selected }
    LazyColumn(verticalArrangement=Arrangement.spacedBy(18.dp)){
        item{Panel{
            Text(selected,fontSize=82.sp,fontWeight=FontWeight.Bold,color=MaterialTheme.colorScheme.primary)
            Text(if(pinyin.kind=="initial")"声母" else "韵母",style=MaterialTheme.typography.labelLarge)
            Text("口型小提示",fontWeight=FontWeight.Bold);Text(pinyin.hint,lineHeight=26.sp)
            Text("${pinyin.example}  ·  ${pinyin.examplePinyin}",fontSize=23.sp)
            if (pinyin.symbol != "o") SpeechButton(vm, "♫ 听例字", pinyin.speech)
            pinyin.referenceNote?.let{Text(it,lineHeight=25.sp,color=MaterialTheme.colorScheme.primary)}
        }}
        item{Panel{
            Text("第 ${lesson.unit} 单元 · 第 ${lesson.number} 课",style=MaterialTheme.typography.labelLarge)
            Text(lesson.title,fontSize=30.sp,fontWeight=FontWeight.Bold)
            FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp)){lesson.symbols.forEach{s->FilterChip(selected==s,{vm.stopSpeech();selected=s},label={Text(s,fontSize=29.sp)})}}
            if (lesson.readSyllables.isNotEmpty()) {
                Text("整体认读音节", fontWeight = FontWeight.Bold)
                Text(lesson.readSyllables.joinToString("   "), fontSize = 24.sp)
            }
            Text("拼读小提示",fontWeight=FontWeight.Bold)
            Text(lesson.rule,lineHeight=26.sp)
            lesson.spellings.forEach{Text(it,fontSize=19.sp,lineHeight=29.sp)}
            LessonActions(vm, current, lesson.id in vm.progress.learnedPinyin, "我学完这一课啦", review,
                previous = data.lessons.getOrNull(lesson.number - 2)?.let { Lesson.Pinyin(it) },
                next = data.lessons.getOrNull(lesson.number)?.let { Lesson.Pinyin(it) })
        }}
        item{MemorySceneView(vm,"pinyin",selected)}
    }
}
@Composable fun AlphabetPage(vm:AppState){
    val data=vm.curriculum.alphabet
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(22.dp),verticalArrangement=Arrangement.spacedBy(20.dp)){
        item { PageTitle("认识字母") }
        item{Text("已认识 ${vm.progress.learnedLetters.size} / 26 个字母",color=MaterialTheme.colorScheme.primary)}
        data.groups.forEach{group->item{Column(verticalArrangement=Arrangement.spacedBy(14.dp)){
            SectionTitle(group.label)
            LetterCatalog(vm,data.letters.filter{it.id in group.letters})
        }}}
        item{SubjectGames(vm,"alphabet")}
    }
}
@Composable private fun LetterCatalog(vm:AppState,letters:List<LetterLesson>){BoxWithConstraints{
    val columns=if(maxWidth>=700.dp)6 else if(maxWidth>=500.dp)4 else if(maxWidth>=360.dp)3 else 2
    Column(verticalArrangement=Arrangement.spacedBy(10.dp)){
        letters.chunked(columns).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(10.dp)){
            row.forEach{l->OutlinedCard(onClick={vm.openLesson(Lesson.Letter(l))},modifier=Modifier.weight(1f),shape=RoundedCornerShape(17.dp),colors=CardDefaults.outlinedCardColors(containerColor=MaterialTheme.colorScheme.surface)){
                Column(Modifier.fillMaxWidth().padding(10.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(6.dp)){
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(l.uppercase + l.lowercase, fontSize = 31.sp, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
                        if (l.id in vm.progress.learnedLetters) {
                            Text(" ✓", Modifier.semantics { contentDescription = "已认识" }, color = MaterialTheme.colorScheme.primary)
                        }
                    }
                    Text(l.emoji,fontSize=28.sp);Text(l.word,style=MaterialTheme.typography.labelLarge)
                }
            }}
            repeat(columns-row.size){Spacer(Modifier.weight(1f))}
        }}
    }
}}
@Composable private fun AlphabetDetails(vm: AppState, current: Lesson.Letter, review: () -> Unit) {
    val data = vm.curriculum.alphabet
    val letter = current.letter
    val index = data.letters.indexOf(letter)
    LazyColumn(verticalArrangement=Arrangement.spacedBy(18.dp)){
        item{Panel{
            Text("${letter.uppercase} ${letter.lowercase}",fontSize=76.sp,fontWeight=FontWeight.Bold,color=MaterialTheme.colorScheme.primary)
            SpeechButton(vm,"♫ 听字母 ${letter.uppercase}",letter.uppercase,"en-US")
            Text("${letter.emoji}  ${letter.word}",fontSize=35.sp,fontWeight=FontWeight.Bold)
            Text(letter.translation,fontSize=21.sp);SpeechButton(vm,"♫ 听单词 ${letter.word}",letter.word,"en-US")
            Text(letter.hint,lineHeight=27.sp)
            LessonActions(vm, current, letter.id in vm.progress.learnedLetters, "我认识这个字母啦", review,
                previous = data.letters.getOrNull(index - 1)?.let { Lesson.Letter(it) },
                next = data.letters.getOrNull(index + 1)?.let { Lesson.Letter(it) })
        }}
        item{MemorySceneView(vm,"alphabet",letter.uppercase+letter.lowercase)}
        item{LessonTracing(vm,"alphabet:${letter.uppercase}${letter.lowercase}")}
    }
}
@Composable fun CourseDialog(vm: AppState, lesson: Lesson) {
    var attempt by rememberSaveable(lesson) { mutableIntStateOf(0) }
    val review = {
        vm.stopSpeech()
        attempt += 1
    }
    LessonDialog(lesson.title, vm::closeLesson) {
        key(lesson, attempt) {
            when (lesson) {
                is Lesson.Number -> NumberDetails(vm, lesson, review)
                is Lesson.Pinyin -> PinyinDetails(vm, lesson, review)
                is Lesson.Letter -> AlphabetDetails(vm, lesson, review)
            }
        }
    }
}

@Composable private fun LessonDialog(title:String,dismiss:()->Unit,content:@Composable ()->Unit){
    Dialog(onDismissRequest=dismiss,properties=DialogProperties(usePlatformDefaultWidth=false)){
        Surface(Modifier.widthIn(max=980.dp).fillMaxWidth(.96f).fillMaxHeight(.95f).imePadding(),shape=RoundedCornerShape(24.dp),color=MaterialTheme.colorScheme.background){
            Column(Modifier.padding(16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
                Row(verticalAlignment=Alignment.CenterVertically){Text(title,Modifier.weight(1f),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold);TextButton(onClick=dismiss,modifier=Modifier.heightIn(min=48.dp)){Text("关闭")}}
                Box(Modifier.weight(1f)){content()}
            }
        }
    }
}
@Composable private fun LessonActions(
    vm: AppState, current: Lesson, learned: Boolean, finishLabel: String,
    review: () -> Unit, previous: Lesson?, next: Lesson?
) {
    val recommended = if (learned) vm.learningPath.recommendation(current.subject) else null
    val suggestedLesson = recommended?.takeUnless { it.mode == LearningStep.Mode.REVIEW }?.lesson
    val home = { vm.page = Page.HOME }
    if (recommended == null) {
        PrimaryButton(finishLabel, { vm.finishLesson(current) }, Modifier.fillMaxWidth())
    } else if (recommended.mode == LearningStep.Mode.REVIEW) {
        Text("三科都学完啦！", color = MaterialTheme.colorScheme.primary)
        PrimaryButton("回到首页", home, Modifier.fillMaxWidth())
    } else {
        Text("这一课学完啦 ✓", color = MaterialTheme.colorScheme.primary)
        PrimaryButton(recommended.actionLabel, { vm.openLesson(recommended.lesson) }, Modifier.fillMaxWidth())
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (learned) {
            OutlinedButton(onClick = review) { Text("再学一遍") }
            if (recommended?.mode != LearningStep.Mode.REVIEW) {
                OutlinedButton(onClick = home) { Text("回到首页") }
            }
        }
        if (previous != null && previous != suggestedLesson) {
            TextButton(onClick = { vm.openLesson(previous) }) { Text("← 上一个") }
        }
        if (next != null && next != suggestedLesson) {
            TextButton(onClick = { vm.openLesson(next) }) { Text("下一个 →") }
        }
    }
}
