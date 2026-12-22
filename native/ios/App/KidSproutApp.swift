import SwiftUI
import AVFoundation
#if os(iOS)
import KidSproutCore
#else
import AppKit
#endif

@main
struct KidSproutApp: App {
    @AppStorage("sprout-appearance") private var appearance: AppAppearance = .system
    @StateObject private var model = AppModel()
    @StateObject private var board = DrawingModel(report: { Telemetry.shared.record($0) })
    init() {
        #if os(macOS) && DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-AppleInterfaceStyle"), index + 1 < arguments.count {
            switch arguments[index + 1] {
            case "Dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
            case "Light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
            default: break
            }
        }
        #endif
    }
    var body: some Scene {
        #if os(macOS)
        Window("萌呀启蒙", id: "main") {
            RootView().environmentObject(model).environmentObject(board)
                .tint(Sprout.accent)
                .preferredColorScheme(appearance.colorScheme)
                .frame(minWidth: 760, minHeight: 600)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    board.endStroke()
                    board.save()
                }
        }
            .defaultSize(width: 1200, height: 850).windowResizability(.contentMinSize)
        #else
        WindowGroup { RootView().environmentObject(model).environmentObject(board).tint(Sprout.accent).preferredColorScheme(appearance.colorScheme) }
        #endif
    }
}

@MainActor enum LearningAudio {
    static func preparePlayback() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // 点读和小鼓使用媒体音量，不受响铃静音影响，也不暂停其他应用的音频。
        if session.category != .playback || session.mode != .default || !session.categoryOptions.contains(.mixWithOthers) {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        // 来电等中断会使会话失效；只在实际播放前激活。
        try session.setActive(true)
        #endif
    }
}

@MainActor final class AppModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var progress: LearningProgress { didSet { repository.save(progress) } }
    @Published private(set) var lastSubject = UserDefaults.standard.string(forKey: "sprout-last-learning-subject")
        .flatMap(NativeSubject.init(rawValue:))
    var learningPath: LearningPath? { curriculum.map { LearningPath(curriculum: $0, progress: progress) } }
    @Published private(set) var recentGameIDs: [String] = []
    @Published private(set) var speechIssue: String?
    let curriculum: Curriculum?
    let activities: ActivityLibrary?
    private let repository = ProgressRepository()
    private let speaker = AVSpeechSynthesizer()
    private var speechCompletion: (() -> Void)?
    private var activeUtterance: AVSpeechUtterance?
    override init() {
        progress = repository.load()
        curriculum = Bundle.main.url(forResource: "curriculum", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? Curriculum.decode($0) }
        activities = Bundle.main.url(forResource: "activities", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? ActivityLibrary.decode($0) }
        super.init()
        recentGameIDs = RecentActivityHistory.normalized(UserDefaults.standard.stringArray(forKey: "sprout-recent-games-v1") ?? [], allowedIDs: activities?.games.map(\.id) ?? [])
        speaker.delegate = self
        #if os(iOS)
        speaker.usesApplicationAudioSession = true
        #endif
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"
        progress.visitDates.insert(format.string(from: Date()))
    }
    @discardableResult
    func speak(_ text: String, language: String = "zh-CN", completion: (() -> Void)? = nil) -> Bool {
        stopSpeaking()
        guard progress.soundEnabled else { return false }
        guard let voice = AVSpeechSynthesisVoice(language: language) else {
            speechIssue = "请在系统设置中下载\(language.hasPrefix("en") ? "英文" : "普通话")语音后再试。"
            return false
        }
        do {
            try LearningAudio.preparePlayback()
        } catch {
            speechIssue = "声音暂时无法播放，请检查音频输出后再试。"
            return false
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = language.hasPrefix("en") ? 0.42 : 0.40
        activeUtterance = utterance; speechCompletion = completion
        speaker.speak(utterance)
        return true
    }
    func stopSpeaking() {
        if speechIssue != nil { speechIssue = nil }
        speechCompletion = nil; activeUtterance = nil; speaker.stopSpeaking(at: .immediate)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.activeUtterance === utterance else { return }
            let completion = self.speechCompletion
            self.speechCompletion = nil; self.activeUtterance = nil
            completion?()
        }
    }
    func markLearned(_ lesson: Lesson) {
        var updated = progress
        let newlyLearned: Bool
        switch lesson {
        case .number(let value):
            updated.lastNumber = value
            newlyLearned = updated.learnedNumbers.insert(value).inserted
        case .pinyin(let item):
            updated.lastPinyin = item.id
            newlyLearned = updated.learnedPinyin.insert(item.id).inserted
        case .letter(let letter):
            updated.lastLetter = letter.id
            newlyLearned = updated.learnedLetters.insert(letter.id).inserted
        }
        if updated != progress { progress = updated }
        if newlyLearned, lastSubject != lesson.subject {
            lastSubject = lesson.subject
            UserDefaults.standard.set(lesson.subject.rawValue, forKey: "sprout-last-learning-subject")
        }
    }
    func reward() { progress.stars += 1; progress.gamesCompleted += 1 }
    func recordGameVisit(_ game: NativeGame) {
        recentGameIDs = RecentActivityHistory.recording(game.id, in: recentGameIDs, allowedIDs: activities?.games.map(\.id) ?? [])
        UserDefaults.standard.set(recentGameIDs, forKey: "sprout-recent-games-v1")
    }
}

struct SpeechNotice: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let issue = model.speechIssue {
            Label(issue, systemImage: "speaker.slash").font(.subheadline).foregroundStyle(Sprout.orange)
        }
    }
}

extension View {
    func onPlaybackInterrupted(_ action: @escaping () -> Void) -> some View {
        #if os(iOS)
        self.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                action()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in action() }
        #else
        self
        #endif
    }
}

enum Area: String, CaseIterable, Identifiable {
    case home, numbers, pinyin, alphabet, drawing, games, parents
    var id: String { rawValue }
    static let sidebar: [Self] = [.home, .numbers, .pinyin, .alphabet, .drawing, .games]
    static let bottomTabs: [Self] = [.home, .drawing, .games]
    var bottomTab: Area { subject == nil ? self : .home }
    var title: String { switch self { case .home: "探索首页"; case .numbers: "数字乐园"; case .pinyin: "拼音天地"; case .alphabet: "字母森林"; case .drawing: "小小画板"; case .games: "游戏大厅"; case .parents: "给爸爸妈妈的话" } }
    var shortTitle: String { switch self { case .home: "学习"; case .numbers: "数字"; case .pinyin: "拼音"; case .alphabet: "字母"; case .drawing: "画板"; case .games: "游戏"; case .parents: "家长" } }
    var symbol: String { switch self { case .home: "house"; case .numbers: "123.rectangle"; case .pinyin: "character.book.closed"; case .alphabet: "textformat.abc"; case .drawing: "paintpalette"; case .games: "gamecontroller"; case .parents: "heart" } }
    var subject: NativeSubject? { NativeSubject(rawValue: rawValue) }
}

private extension NativeSubject {
    var area: Area {
        switch self {
        case .numbers: .numbers
        case .pinyin: .pinyin
        case .alphabet: .alphabet
        }
    }
}

@MainActor final class LearningNavigation: ObservableObject {
    struct Presentation: Identifiable {
        enum Content { case lesson(Lesson), tone(PinyinTone) }
        let id = UUID()
        let content: Content
    }

    @Published var area: Area = .home
    @Published var presentation: Presentation?

    func open(_ lesson: Lesson) {
        area = lesson.subject.area
        presentation = Presentation(content: .lesson(lesson))
    }

    func goHome() {
        presentation = nil
        area = .home
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("sprout-appearance") private var appearance: AppAppearance = .system
    @StateObject private var navigation = LearningNavigation()
    @ObservedObject private var telemetry = Telemetry.shared
    private var area: Area { navigation.area }
    @State private var showAuthor = false
    @State private var showParents = false
    @State private var showAchievements = false
    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 700 && geometry.size.height >= 480
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if wide { sidebar.frame(width: 210); Rectangle().fill(Sprout.line).frame(width: 1) }
                    VStack(spacing: 0) {
                        topbar(wide: wide)
                        if !wide, area.subject != nil { subjectSwitcher }
                        if model.curriculum == nil || model.activities == nil {
                            ContentUnavailableView("课程资源暂时无法读取", systemImage: "book.closed", description: Text("请重新构建应用，确保 curriculum.json、activities.json 与插画已一起打包。"))
                        } else {
                            NavigationStack {
                                content(wide: wide)
                                    #if os(iOS)
                                    .toolbar(wide ? .automatic : .hidden, for: .navigationBar)
                                    #endif
                            }.id(area)
                        }
                    }
                }
                if !wide { bottomNavigation(short: geometry.size.height < 440) }
            }.background(Sprout.background).foregroundStyle(Sprout.ink)
        }
        .onChange(of: area) { _, _ in model.stopSpeaking() }
        .onPlaybackInterrupted { model.stopSpeaking() }
        .onAppear {
            Telemetry.shared.start(success: model.curriculum != nil && model.activities != nil)
        }
        .sheet(isPresented: Binding(
            get: { telemetry.shouldPromptCrashChoice },
            set: { _ in }
        )) {
            CrashReportChoice().interactiveDismissDisabled()
        }
        .sheet(isPresented: Binding(
            get: { navigation.presentation != nil },
            set: { if !$0 { navigation.presentation = nil } }
        ), onDismiss: { model.stopSpeaking() }) { PresentedCourse() }
        .sheet(isPresented: $showAuthor) { AuthorView().environmentObject(model) }
        .sheet(isPresented: $showParents) { NavigationStack { ParentsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showParents = false } } } }.frame(idealWidth: 650, idealHeight: 750) }
        .sheet(isPresented: $showAchievements) { GrowthRecordView().environmentObject(model) }
        .environmentObject(navigation)
    }
    private var sidebar: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill").font(.system(size: 28)).foregroundStyle(Sprout.green)
                VStack(alignment: .leading, spacing: 5) { Text("萌呀启蒙").font(.title3.bold()); Text("SPROUT · 每天一点点").font(.system(size: 8)).tracking(1).foregroundStyle(Sprout.muted) }
            }.padding(.vertical, 16)
            Text("学习地图 / LET’S EXPLORE").font(.system(size: 9, weight: .medium)).foregroundStyle(Sprout.muted).padding(.top, 14)
            ForEach(Area.sidebar) { destination in
                Button { navigation.area = destination } label: {
                    HStack(spacing: 12) {
                        if let subject = destination.subject {
                            Text(subject.monogram).font(.system(size: 20, weight: .bold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.65).frame(width: 28).foregroundStyle(subject.accent)
                        }
                        else { Image(systemName: destination.symbol).font(.system(size: 19)).frame(width: 28) }
                        Text(destination.title).font(.subheadline.weight(area == destination ? .semibold : .regular)); Spacer(minLength: 0)
                        if area == destination { Circle().fill(Sprout.green).frame(width: 5, height: 5) }
                    }.padding(.horizontal, 12).frame(minHeight: 48).background(area == destination ? Sprout.mint : .clear, in: RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(SproutCardButton()).accessibilityIdentifier("nav-\(destination.rawValue)").accessibilityAddTraits(area == destination ? .isSelected : [])
            }
            Spacer(minLength: 10)
            VStack(alignment: .leading, spacing: 12) {
                Label("每一点进步，都在发芽", systemImage: "sparkles").font(.caption.bold())
                Text("认识了 \(model.progress.learnedNumbers.count + model.progress.learnedPinyin.count + model.progress.learnedLetters.count) 位新朋友").font(.caption2).foregroundStyle(Sprout.muted)
                ProgressView(value: Double(model.progress.learnedNumbers.count + model.progress.learnedPinyin.count + model.progress.learnedLetters.count), total: 51).tint(Sprout.green)
            }.padding(16).background(Sprout.mint, in: RoundedRectangle(cornerRadius: 17))
            Button { showParents = true } label: { Label("给爸爸妈妈的话", systemImage: "heart").font(.subheadline).frame(minHeight: 44) }.buttonStyle(SproutCardButton())
            Button { showAuthor = true } label: { Label("关于作者", systemImage: "person.crop.circle").font(.subheadline).frame(minHeight: 44) }.buttonStyle(SproutCardButton())
            Text("愿每一份好奇，都被温柔看见。").font(.system(size: 9)).foregroundStyle(Sprout.muted)
        }.padding(16)
        }.background(Sprout.panel)
    }
    private func topbar(wide: Bool) -> some View {
        HStack(spacing: wide ? 12 : 4) {
            if !wide, area.subject != nil {
                Button(action: navigation.goHome) {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                }
                .buttonStyle(SproutCardButton())
                .accessibilityLabel("返回学习首页")
                .accessibilityIdentifier("backToLearning")
            }
            if wide {
                Text("萌呀启蒙  /  \(area.title)").font(.caption).foregroundStyle(Sprout.muted).lineLimit(1)
            } else {
                Text(area == .home ? "萌呀启蒙" : area.title)
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.leading, area.subject == nil ? 8 : 0)
            }
            Spacer(minLength: 0)
            if wide { Label("第 \(model.progress.visitDates.count) 天打卡", systemImage: "flame").font(.caption2).foregroundStyle(Sprout.gold).padding(8).background(Sprout.goldWash, in: Capsule()) }
            Menu {
                Picker("外观", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                }
            } label: {
                Image(systemName: appearance.symbol).frame(width: 40, height: 44)
            }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("外观：\(appearance.title)").accessibilityIdentifier("appearance-menu").help("切换浅色、深色或跟随系统")
            Button { model.progress.soundEnabled.toggle(); if !model.progress.soundEnabled { model.stopSpeaking() } } label: { Image(systemName: model.progress.soundEnabled ? "speaker.wave.2" : "speaker.slash").frame(width: 44, height: 44) }.buttonStyle(SproutCardButton()).accessibilityLabel(model.progress.soundEnabled ? "关闭声音" : "开启声音")
            Button { showAchievements = true } label: { Image(systemName: "medal").frame(width: 44, height: 44) }.buttonStyle(SproutCardButton()).accessibilityLabel("我的成就")
            if !wide { Menu { Button("给爸爸妈妈的话") { showParents = true }; Button("关于作者") { showAuthor = true } } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }.accessibilityLabel("更多").accessibilityIdentifier("nav-more") }
        }.padding(.horizontal, wide ? 22 : 10).padding(.vertical, 5).background(Sprout.background).overlay(alignment: .bottom) { Rectangle().fill(Sprout.line).frame(height: 1) }
    }
    private var subjectSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(NativeSubject.allCases) { subject in
                let selected = area.subject == subject
                Button { navigation.area = subject.area } label: {
                    Text(subject.area.shortTitle)
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selected ? Sprout.panel : subject.accent)
                        .background(selected ? subject.accent : subject.wash, in: RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(SproutCardButton())
                .accessibilityIdentifier("subject-\(subject.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(.horizontal, 18).padding(.top, 8)
    }
    private func bottomNavigation(short: Bool) -> some View {
        let layout = short ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 4))
        return HStack(spacing: 6) {
            ForEach(Area.bottomTabs) { destination in
                let selected = area.bottomTab == destination
                Button { navigation.area = destination } label: {
                    layout {
                        Image(systemName: destination == .home ? "book" : destination.symbol)
                            .font(.system(size: 21, weight: selected ? .semibold : .regular))
                        Text(destination.shortTitle).font(.subheadline.weight(selected ? .bold : .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: short ? 44 : 60)
                    .background(selected ? Sprout.mint : .clear, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(SproutCardButton())
                .foregroundStyle(selected ? Sprout.green : Sprout.muted)
                .accessibilityLabel(destination.shortTitle)
                .accessibilityIdentifier("nav-\(destination.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(.horizontal, 10).padding(.vertical, 5).background(Sprout.panel)
            .overlay(alignment: .top) { Rectangle().fill(Sprout.line).frame(height: 1) }
    }
    @ViewBuilder private func content(wide: Bool) -> some View {
        switch area {
        case .home: ExploreView(compact: !wide)
        case .numbers: NumbersView()
        case .pinyin: PinyinView()
        case .alphabet: AlphabetView()
        case .drawing: DrawingView()
        case .games: Page { SectionHeader(eyebrow: "THE PLAYROOM", title: "把学习，变成一场游戏", detail: "60 个小小挑战。不计时、不比较，试一试就很棒。"); GameLibraryView() }
        case .parents: ParentsView()
        }
    }
}

struct ExploreView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: LearningNavigation
    @Environment(\.dynamicTypeSize) private var typeSize
    let compact: Bool

    var body: some View {
        Page {
            if compact {
                compactLearning
            } else {
                SectionHeader(eyebrow: "HELLO, LITTLE EXPLORER", title: "嗨，小小探险家 ☀", detail: "今天的小发现，会长成明天的大本领。")
                continuing
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { heroCopy.frame(minWidth: 270); heroArt.frame(minWidth: 240, maxWidth: 400) }
                    VStack(alignment: .leading, spacing: 12) { heroCopy; heroArt.frame(height: 210) }
                }.padding(26).background(Sprout.yellow, in: RoundedRectangle(cornerRadius: 25))
                SectionHeader(eyebrow: "PICK A LITTLE ADVENTURE", title: "今天，想去哪里玩？", detail: "三片小天地，慢慢探索就好")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 16) {
                    ForEach(NativeSubject.allCases) { subject in subjectCard(subject) }
                }
            }
            featured
            Button { navigation.area = .drawing } label: {
                HStack(spacing: 18) { Image(systemName: "pencil.and.scribble").font(.system(size: 35)); VStack(alignment: .leading, spacing: 6) { Text("小小画板").font(.title3.bold()); Text("让想象力，跟着小手自由生长。").font(.caption) }; Spacer(); Image(systemName: "arrow.right") }.padding(23).background(Sprout.mint, in: RoundedRectangle(cornerRadius: 19))
            }.buttonStyle(.plain).foregroundStyle(Sprout.green)
            Text("每天 5–10 分钟 · 陪伴，是最好的启蒙").font(.caption).foregroundStyle(Sprout.muted).frame(maxWidth: .infinity).padding(.vertical, 12)
        }
    }
    @ViewBuilder private var compactLearning: some View {
        if let path = model.learningPath {
            VStack(spacing: 16) {
                HStack {
                    Text("今天学什么？").font(.system(.title, design: .rounded, weight: .bold))
                    Spacer(minLength: 0)
                    if !typeSize.isAccessibilitySize {
                        NativeIllustration(name: "number_garden").frame(width: 128, height: 76).accessibilityHidden(true)
                    }
                }
                primaryAction(path)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    ForEach(path.steps, id: \.lesson.subject) { step in
                        compactSubjectCard(step)
                    }
                }
            }
        }
    }
    private func compactSubjectCard(_ step: LearningStep) -> some View {
        let subject = step.lesson.subject
        let count = learned(subject)
        let maximum = total(subject)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            Button { navigation.area = subject.area } label: {
                VStack(spacing: 7) {
                    Text(subject == .pinyin ? "ā ō ē" : subject.monogram)
                        .font(.system(size: 30, weight: .bold, design: subject == .pinyin ? .serif : .rounded))
                        .lineLimit(1).minimumScaleFactor(0.65)
                    Text(subject.area.shortTitle).font(.headline)
                    ProgressView(value: Double(count), total: Double(maximum)).tint(subject.accent)
                    Text("\(count) / \(maximum)").font(.caption.monospacedDigit())
                }.padding(.horizontal, 10).padding(.vertical, 14).frame(maxWidth: .infinity)
            }
            .accessibilityLabel("\(subject.title)，课程目录，已学 \(count) 项，共 \(maximum) 项")
            .accessibilityIdentifier("subject-\(subject.rawValue)")
            Button { navigation.open(step.lesson) } label: {
                HStack(spacing: 4) {
                    Text(shortLessonLabel(step)).font(.subheadline.bold())
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Sprout.panel, in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityLabel("\(subject.title)，\(step.actionLabel)")
            .accessibilityIdentifier("continue-\(subject.rawValue)")
            .padding(.horizontal, 6).padding(.bottom, 6)
        }
        .buttonStyle(SproutCardButton())
        .foregroundStyle(subject.accent)
        .background(subject.wash, in: RoundedRectangle(cornerRadius: 19))
    }
    private func shortLessonLabel(_ step: LearningStep) -> String {
        if step.mode == .review { return "复习" }
        if case .pinyin(let lesson) = step.lesson { return "第 \(lesson.number) 课" }
        return step.lesson.title
    }
    @ViewBuilder private func primaryAction(_ path: LearningPath) -> some View {
        if let recommended = path.homeRecommendation(lastSubject: model.lastSubject) {
            Button(recommended.actionLabel) { navigation.open(recommended.lesson) }
                .buttonStyle(BigButton()).accessibilityIdentifier("continueLearning")
        }
    }
    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("✦ 好奇的小脑袋，欢迎来到").font(.caption).foregroundStyle(Sprout.gold)
            Text("小小的你，\n有大大的探索力。").font(.system(size: 34, weight: .bold, design: .rounded)).fixedSize(horizontal: false, vertical: true)
            Text("认数字、学拼音、读字母。\n把每一个「我会啦」，装进成长的小口袋。").font(.subheadline).lineSpacing(6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var heroArt: some View {
        ZStack(alignment: .topTrailing) { NativeIllustration(name: "number_garden"); Text("A a").font(.system(size: 56, weight: .bold, design: .rounded)).foregroundStyle(Sprout.gold).rotationEffect(.degrees(8)).offset(y: -10); Text("ā").font(.system(size: 60, weight: .medium, design: .serif)).foregroundStyle(Sprout.purple).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) }.accessibilityHidden(true)
    }
    private func subjectCard(_ subject: NativeSubject) -> some View {
        Button { navigation.area = subject.area } label: {
            VStack(alignment: .leading, spacing: 13) {
                HStack { Text(subject == .numbers ? "01 / 数字启蒙" : subject == .pinyin ? "02 / 中文启蒙" : "03 / 英语启蒙").font(.caption); Spacer(); Image(systemName: "arrow.up.right") }
                Text(subject == .numbers ? "1 2 3" : subject == .pinyin ? "a o e" : "A a").font(.system(size: 57, weight: .bold, design: subject == .pinyin ? .serif : .rounded)).frame(maxWidth: .infinity).padding(.vertical, 8)
                Text(subject.title).font(.title2.bold())
                Text(subject == .numbers ? "从 1 数到 10，再认识 0" : subject == .pinyin ? "跟着课次小路，慢慢学会拼读" : "从 Aa 到 Zz，打开字母的奇妙森林").font(.caption).lineSpacing(4)
                Divider().overlay(subject.accent.opacity(0.15))
                HStack { Text("\(learned(subject)) / \(total(subject)) 位新朋友"); Spacer(); Text("20 个小游戏") }.font(.caption2)
                ProgressView(value: Double(learned(subject)), total: Double(total(subject))).tint(subject.accent)
            }.padding(21).background(subject.wash, in: RoundedRectangle(cornerRadius: 21)).overlay(RoundedRectangle(cornerRadius: 21).stroke(subject.accent.opacity(0.18)))
        }.buttonStyle(SproutCardButton()).foregroundStyle(subject.accent)
    }
    @ViewBuilder private var continuing: some View {
        if let path = model.learningPath {
            Panel {
                primaryAction(path)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 12) {
                    ForEach(path.steps, id: \.lesson.subject) { step in
                        let subject = step.lesson.subject
                        Button { navigation.open(step.lesson) } label: {
                            HStack(spacing: 13) {
                                Text(subject.monogram).font(.title3.bold()).frame(width: 44, height: 46)
                                    .background(subject.wash, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(subject.accent)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(subject.title).font(.subheadline.bold())
                                    Text(continueLabel(step)).font(.caption).foregroundStyle(Sprout.muted)
                                }
                                Spacer()
                                Image(systemName: "arrow.right").foregroundStyle(Sprout.muted)
                            }.frame(minHeight: 60)
                        }.buttonStyle(SproutCardButton())
                            .accessibilityLabel("\(subject.title)，\(step.actionLabel)")
                            .accessibilityIdentifier("continue-\(subject.rawValue)")
                    }
                }
            }
        }
    }
    private var featured: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack { SectionHeader(eyebrow: "LEARN THROUGH PLAY", title: "玩一会，也学一点"); Spacer(); Button("全部游戏 →") { navigation.area = .games }.buttonStyle(.plain).font(.caption).foregroundStyle(Sprout.green) }
            if let games = model.activities?.games { ForEach(["numbers-count", "pinyin-listen", "alphabet-match"], id: \.self) { id in if let game = games.first(where: { $0.id == id }) { GameCard(game: game, compact: true) } } }
        }
    }
    private func learned(_ subject: NativeSubject) -> Int { switch subject { case .numbers: model.progress.learnedNumbers.count; case .pinyin: model.progress.learnedPinyin.count; case .alphabet: model.progress.learnedLetters.count } }
    private func total(_ subject: NativeSubject) -> Int { subject == .numbers ? 11 : subject == .pinyin ? 14 : 26 }
    private func continueLabel(_ step: LearningStep) -> String {
        let prefix = step.mode == .review ? "复习 · " : ""
        switch step.lesson {
        case .number: return prefix + step.lesson.title
        case .pinyin(let lesson): return prefix + "第 \(lesson.number) 课  \(lesson.title)"
        case .letter(let letter): return prefix + "\(letter.uppercase)\(letter.lowercase)  \(letter.word)"
        }
    }
}

struct GrowthRecordView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { Page { SectionHeader(eyebrow: "LITTLE ACHIEVEMENTS", title: "每一点进步，都在发芽", detail: "不着急，也不用和别人比。今天的你，已经很了不起。")
            Panel { Text("\(model.progress.stars) 颗小星星").font(.largeTitle.bold()).foregroundStyle(Sprout.gold); Text("完成 \(model.progress.gamesCompleted) 次游戏 · 来探索了 \(model.progress.visitDates.count) 天").font(.subheadline) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 13)], spacing: 13) {
                ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
                    VStack(spacing: 12) {
                        if badge.earned { Text(badge.symbol).font(.system(size: 35)) } else { Image(systemName: "lock").font(.system(size: 32)).foregroundStyle(Sprout.muted) }
                        Text(badge.title).font(.headline)
                        Text(badge.detail).font(.caption).foregroundStyle(Sprout.muted)
                        Text(badge.earned ? "已获得 · 你真棒！" : "等待你来点亮").font(.caption2).foregroundStyle(badge.earned ? Sprout.green : Sprout.muted)
                    }.padding(18).frame(maxWidth: .infinity, minHeight: 170).background(badge.earned ? Sprout.goldWash : Sprout.panel, in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(Sprout.line))
                }
            }
            ForEach(NativeSubject.allCases) { subject in Panel { Text(subject.title).font(.title3.bold()).foregroundStyle(subject.accent); Text(subject == .numbers ? "认识 \(model.progress.learnedNumbers.count) / 11 个数字" : subject == .pinyin ? "走过 \(model.progress.learnedPinyin.count) / 14 课拼音小路" : "认识 \(model.progress.learnedLetters.count) / 26 位字母朋友") } }
        }.toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }.navigationTitle("我的小成就") }.frame(idealWidth: 600, idealHeight: 700)
    }
    private var badges: [(title: String, detail: String, earned: Bool, symbol: String)] {
        [("第一位朋友", "认识第 1 个数字", !model.progress.learnedNumbers.isEmpty, "🌱"),
         ("数字好伙伴", "认识 5 个数字", model.progress.learnedNumbers.count >= 5, "🌼"),
         ("闪亮小星星", "认识全部 11 个数字", model.progress.learnedNumbers.count == 11, "🌟"),
         ("游戏小能手", "完整通关任意小游戏", model.progress.gamesCompleted > 0, "🏆"),
         ("拼音小萌芽", "完成任意一课拼音学习", !model.progress.learnedPinyin.isEmpty, "🌷"),
         ("拼音好伙伴", "完成全部 14 课拼音", model.progress.learnedPinyin.count == 14, "🦋"),
         ("字母新朋友", "认识第一个英文字母", !model.progress.learnedLetters.isEmpty, "🍃"),
         ("字母收藏家", "认识全部 26 个字母", model.progress.learnedLetters.count == 26, "🌈")]
    }
}
