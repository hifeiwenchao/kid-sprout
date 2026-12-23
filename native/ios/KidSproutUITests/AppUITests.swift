import XCTest

final class AppUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func launch(_ app: XCUIApplication) {
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        app.launch()
    }

    @MainActor func testLearningNavigationAndSubjectSwitching() {
        let app = XCUIApplication()
        launch(app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
        let subjects = ["numbers", "pinyin", "alphabet"]
        let compact = app.frame.width < 700
        let tabs = ["home", "drawing", "games"].map { app.buttons["nav-\($0)"] }
        XCTAssertTrue(tabs[0].isSelected)
        if compact {
            XCTAssertEqual(tabs.map(\.label), ["学习", "画板", "游戏"])
            XCTAssertLessThan(tabs[0].frame.midX, tabs[1].frame.midX)
            XCTAssertLessThan(tabs[1].frame.midX, tabs[2].frame.midX)
            let cards = subjects.map { app.buttons["subject-\($0)"] }
            for (index, subject) in subjects.enumerated() {
                XCTAssertFalse(app.buttons["nav-\(subject)"].exists)
                XCTAssertTrue(cards[index].isHittable)
                XCTAssertEqual(cards[index].frame.midY, cards[0].frame.midY, accuracy: 2)
            }
        }
        capture("learning-navigation", app: app)
        for subject in subjects {
            navigate(subject, app: app)
            let identifier = compact ? "subject-\(subject)" : "nav-\(subject)"
            XCTAssertTrue(app.buttons[identifier].isSelected)
            XCTAssertEqual(tabs[0].isSelected, compact)
            XCTAssertEqual(app.buttons["backToLearning"].exists, compact)
        }
        capture("subject-switching", app: app)
        if compact { tap(app.buttons["backToLearning"], app: app) }
        else { navigate("home", app: app) }
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
        navigate("numbers", app: app)
        navigate("home", app: app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
        for tab in [tabs[1], tabs[2], tabs[0]] {
            tap(tab, app: app)
            XCTAssertTrue(tab.isSelected)
        }
    }

    @MainActor func testLearningNavigationWithLargeTextAndRotation() {
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        launch(app)
        let compact = app.frame.width < 700
        navigate("alphabet", app: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let alphabet = app.buttons[compact ? "subject-alphabet" : "nav-alphabet"]
        XCTAssertTrue(alphabet.waitForExistence(timeout: 5))
        XCTAssertTrue(alphabet.isSelected)
        capture("learning-landscape-large-text", app: app)
        navigate("pinyin", app: app)
        navigate("home", app: app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
    }

    @MainActor func testHomeLessonReviewAndResume() {
        let app = XCUIApplication()
        launch(app)
        let primary = app.buttons["continueLearning"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        let label = primary.label
        XCTAssertTrue(label.contains(" · "), label)
        capture("learning-home", app: app)
        tap(primary, app: app)
        assertOpenLesson(label, app: app)
        finishPinyinIfNeeded(app)
        tap(app.buttons["lessonReview"], app: app)
        assertOpenLesson(label, app: app)
        reveal(app.buttons["lessonHome"], app: app)
        capture("lesson-complete", app: app)
        let next = app.buttons["lessonNext"]
        if next.exists {
            let nextLabel = next.label
            XCTAssertNotEqual(nextLabel.components(separatedBy: " · ").last, label.components(separatedBy: " · ").last)
            tap(next, app: app)
            assertOpenLesson(nextLabel, app: app)
            finishPinyinIfNeeded(app)
        }
        tap(app.buttons["lessonHome"], app: app)
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        let savedLabel = primary.label
        app.terminate()
        launch(app)
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        XCTAssertEqual(primary.label, savedLabel)
    }

    @MainActor func testIndependentSubjectShortcuts() {
        let app = XCUIApplication()
        launch(app)
        for subject in ["pinyin", "alphabet", "numbers"] {
            let previous = app.buttons["continueLearning"].label
            let shortcut = app.buttons["continue-\(subject)"]
            reveal(shortcut, app: app)
            XCTAssertTrue(shortcut.exists)
            let label = shortcut.label
            tap(shortcut, app: app)
            assertOpenLesson(label, app: app)
            finishPinyinIfNeeded(app)
            let next = app.buttons["lessonNext"]
            reveal(app.buttons["lessonHome"], app: app)
            let nextTitle = next.exists ? next.label.components(separatedBy: " · ").last : nil
            tap(app.buttons["lessonHome"], app: app)
            let primary = app.buttons["continueLearning"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            if label.contains("复习") {
                XCTAssertEqual(primary.label, previous)
            } else if let nextTitle {
                XCTAssertTrue(primary.label.hasSuffix(nextTitle), primary.label)
            }
        }
    }

    @MainActor private func assertOpenLesson(_ label: String, app: XCUIApplication) {
        let title = label.components(separatedBy: " · ").last ?? ""
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), title)
        XCTAssertTrue(bar.isHittable)
    }

    @MainActor private func finishPinyinIfNeeded(_ app: XCUIApplication) {
        let finish = app.buttons["完成这一课 ✓"]
        if finish.exists { tap(finish, app: app) }
    }

    @MainActor func testNumberSongAndPageTurnsTeachZeroLast() {
        let app = XCUIApplication()
        launch(app)
        navigate("numbers", app: app)
        tap(app.buttons["听首数字儿歌"], app: app)
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "第1句，")).firstMatch
        let last = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "第11句，")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("一像铅笔"), first.label)
        reveal(last, app: app)
        XCTAssertTrue(last.label.contains("零像鸡蛋"), last.label)
        tap(app.buttons["完成"], app: app)

        tap(app.buttons["lesson1"], app: app)
        reveal(app.buttons["lessonHome"], app: app)
        XCTAssertFalse(app.buttons["← 上一个"].exists)
        tap(app.buttons["完成"], app: app)
        reveal(app.buttons["lesson0"], app: app)
        XCTAssertLessThan(app.buttons["lesson10"].frame.minY, app.buttons["lesson0"].frame.minY)
        tap(app.buttons["lesson10"], app: app)
        let next = app.buttons.matching(NSPredicate(format: "label IN %@", ["下一个 →", "继续学习 · 数字 0"])).firstMatch
        tap(next, app: app)
        assertOpenLesson("数字 0", app: app)
        reveal(app.buttons["← 上一个"], app: app)
        XCTAssertFalse(app.buttons["下一个 →"].exists)
        tap(app.buttons["← 上一个"], app: app)
        assertOpenLesson("数字 10", app: app)
    }

    @MainActor func testNumbersCountingAndProgressRestore() {
        let app = XCUIApplication()
        launch(app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 10))
        capture("explore", app: app)
        navigate("numbers", app: app)
        tap(app.buttons["lesson3"], app: app)
        tap(app.buttons["fruit2"], app: app)
        tap(app.buttons["fruit0"], app: app)
        tap(app.buttons["fruit2"], app: app)
        XCTAssertEqual(app.staticTexts["countFeedback"].label, "已经数过 2 颗草莓")
        tap(app.buttons["记忆小剧场 · 看图记一记"], app: app)
        XCTAssertTrue(app.buttons["重播3记忆动画"].exists)
        capture("numbers", app: app)
        tap(app.buttons["完成"], app: app)
        app.terminate()
        launch(app)
        navigate("numbers", app: app)
        reveal(app.buttons["lesson3"], app: app)
        XCTAssertTrue(app.buttons["lesson3"].label.contains("已认识"))
        tap(app.buttons["lesson0"], app: app)
        tap(app.buttons["zeroApple"], app: app)
        XCTAssertTrue(app.staticTexts["1 个苹果"].exists)
        tap(app.buttons["zeroApple"], app: app)
        XCTAssertTrue(app.staticTexts["0 个苹果"].exists)
        tap(app.buttons["完成"], app: app)
    }

    @MainActor func testBrowsePinyinWithoutChangingProgress() {
        let app = XCUIApplication()
        launch(app)
        let home = app.buttons["continueLearning"].label
        let pinyin = app.buttons["continue-pinyin"].label
        navigate("pinyin", app: app)
        let lesson = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第13课，")).firstMatch
        reveal(lesson, app: app)
        let original = lesson.label
        tap(lesson, app: app)
        assertOpenLesson("拼音第 13 课", app: app)
        XCTAssertTrue(app.buttons["an"].isSelected)
        let next = app.buttons.matching(NSPredicate(format: "label IN %@", ["下一课", "下一个 →", "继续学习 · 拼音第 14 课"])).firstMatch
        tap(next, app: app)
        assertOpenLesson("拼音第 14 课", app: app)
        XCTAssertTrue(app.buttons["ang"].isSelected)
        XCTAssertFalse(app.buttons["下一课"].exists)
        let previous = app.buttons.matching(NSPredicate(format: "label IN %@", ["上一课", "← 上一个", "继续学习 · 拼音第 13 课"])).firstMatch
        tap(previous, app: app)
        assertOpenLesson("拼音第 13 课", app: app)
        XCTAssertTrue(app.buttons["an"].isSelected)
        let learned = original.contains("已学过")
        XCTAssertEqual(app.buttons["完成这一课 ✓"].exists, !learned)
        tap(app.buttons[learned ? "完成" : "关闭"], app: app)
        reveal(lesson, app: app)
        XCTAssertEqual(lesson.label, original)
        navigate("home", app: app)
        XCTAssertEqual(app.buttons["continueLearning"].label, home)
        XCTAssertEqual(app.buttons["continue-pinyin"].label, pinyin)
    }

    @MainActor func testPinyinAlphabetAndCombinedGameFilters() {
        let app = XCUIApplication()
        launch(app)
        navigate("pinyin", app: app)
        let firstLesson = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第1课，")).firstMatch
        tap(firstLesson, app: app)
        XCTAssertTrue(app.buttons["a"].waitForExistence(timeout: 5))
        tap(app.buttons["记忆小剧场 · 看口型记拼音"], app: app)
        XCTAssertTrue(app.buttons["重播a记忆动画"].exists)
        tap(app.buttons["o"], app: app)
        XCTAssertTrue(app.buttons["重播o记忆动画"].exists)
        finishPinyinIfNeeded(app)
        XCTAssertTrue(app.staticTexts["pinyinLessonFeedback"].label.contains("第1课的小叶子收好啦"))
        capture("pinyin", app: app)
        tap(app.buttons["完成"], app: app)
        reveal(firstLesson, app: app)
        XCTAssertTrue(firstLesson.label.contains("已学过"))
        navigate("alphabet", app: app)
        let letterA = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "字母 A，小写 a，")).firstMatch
        tap(letterA, app: app)
        tap(app.buttons["记忆小剧场 · 看图记字母"], app: app)
        XCTAssertTrue(app.buttons["重播Aa记忆动画"].waitForExistence(timeout: 5))
        tap(app.buttons["听字母名 A"], app: app)
        tap(app.buttons["听英文单词 Apple"], app: app)
        tap(app.buttons["小手写一写 · 大小写一起练"], app: app)
        reveal(app.buttons["我练好啦 ✓"], app: app)
        XCTAssertTrue(app.buttons["我练好啦 ✓"].exists)
        capture("alphabet", app: app)
        tap(app.buttons["完成"], app: app)
        reveal(letterA, app: app)
        XCTAssertTrue(letterA.label.contains("已认识"))

        navigate("games", app: app)
        assertGameCount(60, app: app)
        tap(subjectFilter("数字乐园", app: app), app: app)
        assertGameCount(20, app: app)
        tap(app.buttons["gameCategory"], app: app)
        tap(app.buttons["顺序与思考"], app: app)
        let categoryCount = gameCount(app: app)
        XCTAssertGreaterThan(categoryCount, 0)
        XCTAssertLessThan(categoryCount, 20)
        setGameSearch("气球", app: app)
        assertGameCount(1, app: app)
        XCTAssertTrue(app.buttons["game-numbers-balloons"].exists)
        setGameSearch("no-matching-sprout-game", app: app)
        assertGameCount(0, app: app)
        reveal(app.staticTexts["小伙伴还没找到"], app: app)
        XCTAssertTrue(app.staticTexts["小伙伴还没找到"].exists)
        tap(app.buttons["显示全部游戏"], app: app)
        assertGameCount(60, app: app)
        capture("game-filters", app: app)
    }

    @MainActor private func openLastGame(_ game: XCUIElement, app: XCUIApplication) {
        for _ in 0..<8 {
            if game.exists && game.isHittable { break }
            app.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(game.exists && game.isHittable, game.debugDescription)
        game.tap()
    }

    @MainActor func testNumberLessonCanReachLastGameAndReturn() throws {
        let app = XCUIApplication()
        launch(app)
        navigate("numbers", app: app)
        tap(app.buttons["lesson10"], app: app)
        tap(app.buttons["和数字一起玩 →"], app: app)
        XCTAssertTrue(app.navigationBars["数字游戏"].waitForExistence(timeout: 5))
        let cards = app.buttons.matching(identifier: "game-numbers-count")
        let firstGame = try XCTUnwrap(cards.allElementsBoundByIndex.first { $0.isHittable })
        let start = firstGame.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: -180))
        start.press(forDuration: 0.28, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.12)
        XCTAssertTrue(app.navigationBars["数字游戏"].isHittable)
        XCTAssertFalse(app.staticTexts["activityPrompt"].exists)
        let lastGame = app.buttons["game-numbers-equal-share"]
        openLastGame(lastGame, app: app)
        XCTAssertTrue(app.navigationBars["小猫平分鱼"].waitForExistence(timeout: 5))
        tap(app.buttons["关闭"], app: app)
        XCTAssertTrue(lastGame.isHittable)
        tap(app.navigationBars["数字游戏"].buttons.firstMatch, app: app)
        assertOpenLesson("数字 10", app: app)
    }

    @MainActor func testAlphabetLessonCanReachLastGameAndResumeLearning() {
        let app = XCUIApplication()
        launch(app)
        navigate("alphabet", app: app)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "S – Z，")).firstMatch, app: app)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "字母 Z，小写 z，")).firstMatch, app: app)
        tap(app.buttons["和字母一起玩 →"], app: app)
        openLastGame(app.buttons["game-alphabet-alphabet-word-count"], app: app)
        XCTAssertTrue(app.navigationBars["字母积木数数"].waitForExistence(timeout: 5))
        for _ in 1...5 {
            let word = app.staticTexts["activityDisplay"]
            XCTAssertTrue(word.waitForExistence(timeout: 5))
            for _ in word.label { tap(app.buttons["增加一个"], app: app) }
            tap(app.buttons["装好啦"], app: app)
            tap(app.buttons["nextRound"], app: app)
        }
        let action = app.buttons["gameContinueLearning"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        let label = action.label
        tap(action, app: app)
        assertOpenLesson(label, app: app)
        finishPinyinIfNeeded(app)
        tap(app.buttons["lessonHome"], app: app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
    }

    @MainActor func testFeaturedGameContinuesInItsSubject() throws {
        let app = XCUIApplication()
        launch(app)
        let stars = try XCTUnwrap(Int(starCountLabel(app).filter(\.isNumber)))
        let shortcuts = ["alphabet", "numbers", "pinyin"].map { app.buttons["continue-\($0)"].label }
        let unfinished = shortcuts.first { !$0.contains("复习") }
        let title = try XCTUnwrap((unfinished ?? shortcuts[0]).components(separatedBy: " · ").last)
        let expected = (unfinished == nil ? "复习 · " : "继续学习 · ") + title
        tap(app.buttons["game-alphabet-match"], app: app)
        for _ in 1...5 {
            let display = app.staticTexts["activityDisplay"]
            XCTAssertTrue(display.waitForExistence(timeout: 5))
            tap(app.buttons["answer\(display.label.lowercased())"], app: app)
            tap(app.buttons["nextRound"], app: app)
        }
        let action = app.buttons["gameContinueLearning"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, expected)
        capture("game-continue", app: app)
        tap(action, app: app)
        assertOpenLesson(expected, app: app)
        finishPinyinIfNeeded(app)
        tap(app.buttons["完成"], app: app)
        if app.frame.width < 700 {
            XCTAssertTrue(app.buttons["nav-home"].isSelected)
            let subject = expected.contains("字母") ? "alphabet" : expected.contains("数字") ? "numbers" : "pinyin"
            XCTAssertTrue(app.buttons["subject-\(subject)"].isSelected)
        }
        navigate("home", app: app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["nextRound"].exists)
        XCTAssertEqual(Int(starCountLabel(app).filter(\.isNumber)), stars + 1)
    }

    @MainActor func testNestedGameReplacesTheLesson() {
        let app = XCUIApplication()
        launch(app)
        navigate("numbers", app: app)
        tap(app.buttons["lesson0"], app: app)
        tap(app.buttons["找一找空书架 →"], app: app)
        for _ in 1...5 {
            let shelves = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'answer' AND label CONTAINS '空空的'"))
            XCTAssertTrue(shelves.firstMatch.waitForExistence(timeout: 5))
            for shelf in shelves.allElementsBoundByIndex { tap(shelf, app: app) }
            tap(app.buttons["选好啦"], app: app)
            tap(app.buttons["nextRound"], app: app)
        }
        let action = app.buttons["gameContinueLearning"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        let label = action.label
        tap(action, app: app)
        assertOpenLesson(label, app: app)
        finishPinyinIfNeeded(app)
        tap(app.buttons["lessonHome"], app: app)
        XCTAssertTrue(app.buttons["continueLearning"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["zeroApple"].exists)
    }

    @MainActor func testTracingOffersLearningWithoutAwardingAStar() {
        let app = XCUIApplication()
        launch(app)
        let stars = starCountLabel(app)
        openGame("numbers-trace", search: "小手描数字", app: app)
        let paper = app.descendants(matching: .any)["0临摹练写区域"].firstMatch
        reveal(paper, app: app)
        XCTAssertTrue(paper.exists)
        let finish = app.buttons["我练好啦 ✓"]
        XCTAssertTrue(finish.exists)
        XCTAssertFalse(finish.isEnabled)
        let start = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)))
        XCTAssertTrue(finish.isHittable && finish.isEnabled)
        capture("trace-finish", app: app)
        finish.tap()
        XCTAssertTrue(app.buttons["再练一次"].waitForExistence(timeout: 5))
        let action = app.buttons["gameContinueLearning"]
        let label = action.label
        tap(action, app: app)
        assertOpenLesson(label, app: app)
        finishPinyinIfNeeded(app)
        tap(app.buttons["lessonHome"], app: app)
        XCTAssertEqual(starCountLabel(app), stars)
    }

    @MainActor private func starCountLabel(_ app: XCUIApplication) -> String {
        tap(app.buttons["我的成就"], app: app)
        let stars = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '颗小星星'")).firstMatch
        XCTAssertTrue(stars.waitForExistence(timeout: 5))
        let label = stars.label
        tap(app.buttons["完成"], app: app)
        return label
    }

    @MainActor func testFiveRoundChoiceGameRetryAndAnswerLock() throws {
        let app = XCUIApplication()
        launch(app)
        openGame("numbers-find", search: "数字捉迷藏", app: app)
        let names = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        for round in 1...5 {
            let prompt = app.staticTexts["activityPrompt"]
            reveal(prompt, app: app)
            let name = try XCTUnwrap(prompt.label.components(separatedBy: "「").last?.components(separatedBy: "」").first)
            let answer = try XCTUnwrap(names.firstIndex(of: name))
            XCTAssertTrue(app.staticTexts["第 \(round) / 5 关"].exists)
            let wrong = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@", "answer", "answer\(answer)")).firstMatch
            tap(wrong, app: app)
            XCTAssertTrue(app.staticTexts["gameFeedback"].label.contains("再试一次"))
            XCTAssertFalse(app.buttons["nextRound"].exists)
            let correct = app.buttons["answer\(answer)"]
            tap(correct, app: app)
            XCTAssertFalse(correct.isEnabled)
            tap(app.buttons["nextRound"], app: app)
        }
        XCTAssertTrue(app.buttons["再玩一局"].waitForExistence(timeout: 5))
        capture("game-complete", app: app)
        tap(app.buttons["再玩一局"], app: app)
        reveal(app.staticTexts["第 1 / 5 关"], app: app)
        XCTAssertTrue(app.staticTexts["第 1 / 5 关"].exists)
        XCTAssertFalse(app.buttons["nextRound"].exists)
        tap(app.buttons["关闭"], app: app)
    }

    @MainActor func testCountingAndComparisonSupportRetry() {
        let app = XCUIApplication()
        launch(app)
        openGame("numbers-count", search: "数一数水果", app: app)
        let quantity = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "fruit[0-9]+")).count
        if quantity > 0 {
            tap(app.buttons["fruit0"], app: app)
            tap(app.buttons["fruit0"], app: app)
            XCTAssertEqual(app.staticTexts["countFeedback"].label, "已经数了 1 个水果")
        }
        let wrong = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@", "answer", "answer\(quantity)")).firstMatch
        tap(wrong, app: app)
        XCTAssertTrue(app.staticTexts["gameFeedback"].label.contains("再试一次"))
        tap(app.buttons["answer\(quantity)"], app: app)
        XCTAssertTrue(app.buttons["nextRound"].exists)
        tap(app.buttons["关闭"], app: app)
        openGame("numbers-compare", search: "小兔分胡萝卜", app: app)
        tap(app.buttons["basket0"], app: app)
        if !app.buttons["nextRound"].exists {
            XCTAssertTrue(app.staticTexts["gameFeedback"].label.contains("再试一次"))
            tap(app.buttons["basket1"], app: app)
        }
        XCTAssertTrue(app.buttons["nextRound"].exists)
        XCTAssertFalse(app.buttons["basket0"].isEnabled)
        XCTAssertFalse(app.buttons["basket1"].isEnabled)
        capture("comparison-game", app: app)
        tap(app.buttons["关闭"], app: app)
    }

    @MainActor func testGameSearchRevealsResultInLandscape() {
        let app = XCUIApplication()
        launch(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        navigate("games", app: app)
        setGameSearch("记忆翻翻乐", app: app)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            app.typeText("\n")
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3))
        }
        tap(app.buttons["game-numbers-memory"], app: app)
        XCTAssertTrue(app.staticTexts["activityPrompt"].waitForExistence(timeout: 5))
        tap(app.buttons["关闭"], app: app)
    }

    @MainActor func testMemoryAndBalloonGameState() {
        let app = XCUIApplication()
        launch(app)
        openGame("numbers-memory", search: "记忆翻翻乐", app: app)
        let hiddenCards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "翻开第 "))
        XCTAssertEqual(hiddenCards.count, 6)
        XCTAssertTrue(app.staticTexts["第 1 / 3 关"].exists)
        XCTAssertFalse(app.buttons["nextRound"].exists)
        tap(app.buttons["翻开第 1 张卡片"], app: app)
        XCTAssertEqual(hiddenCards.count, 5)
        XCTAssertTrue(app.staticTexts["已找到 0 / 3 对"].exists)
        tap(app.buttons["重新开始"], app: app)
        XCTAssertEqual(hiddenCards.count, 6)
        capture("memory-game", app: app)
        tap(app.buttons["关闭"], app: app)
        openGame("numbers-balloons", search: "数字气球派对", app: app)
        XCTAssertTrue(app.staticTexts["第 1 / 3 关"].exists)
        tap(app.buttons["数字 2 的气球"], app: app)
        XCTAssertTrue(app.staticTexts["gameFeedback"].label.contains("先找数字 1"))
        XCTAssertTrue(app.staticTexts["已经找到 0 / 5 个"].exists)
        for number in 1...5 { tap(app.buttons["数字 \(number) 的气球"], app: app) }
        XCTAssertFalse(app.buttons["数字 1 的气球"].isEnabled)
        tap(app.buttons["nextRound"], app: app)
        reveal(app.staticTexts["下一位数字朋友：6"], app: app)
        XCTAssertTrue(app.staticTexts["第 2 / 3 关"].exists)
        XCTAssertTrue(app.staticTexts["下一位数字朋友：6"].exists)
        capture("balloon-game", app: app)
        tap(app.buttons["关闭"], app: app)
    }

    @MainActor func testDrawingHistoryRestoreAndShare() {
        let app = XCUIApplication()
        launch(app)
        navigate("drawing", app: app)
        selectPen(app)
        let paper = app.otherElements["paper"].firstMatch
        let canvas = app.otherElements["drawingCanvas"].firstMatch
        let region = paper.exists ? paper : canvas
        reveal(region, app: app)
        XCTAssertTrue(region.exists)
        let viewport = app.scrollViews.allElementsBoundByIndex.filter { $0.isHittable }
            .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        let visiblePaper = region.frame.intersection(viewport?.frame ?? app.frame)
        XCTAssertGreaterThan(visiblePaper.height, 0)
        let origin = region.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: visiblePaper.minX - region.frame.minX + visiblePaper.width * 0.2, dy: visiblePaper.minY - region.frame.minY + visiblePaper.height * 0.3))
        let end = origin.withOffset(CGVector(dx: visiblePaper.minX - region.frame.minX + visiblePaper.width * 0.7, dy: visiblePaper.minY - region.frame.minY + visiblePaper.height * 0.6))
        start.press(forDuration: 0.1, thenDragTo: end)
        reveal(app.buttons["undoDrawing"], app: app)
        XCTAssertTrue(app.buttons["undoDrawing"].isEnabled)
        tap(app.buttons["undoDrawing"], app: app)
        XCTAssertTrue(app.buttons["redoDrawing"].isEnabled)
        tap(app.buttons["redoDrawing"], app: app)
        capture("drawing-portrait", app: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        capture("drawing-landscape", app: app)
        XCUIDevice.shared.orientation = .portrait
        navigate("home", app: app)
        app.terminate()
        launch(app)
        navigate("drawing", app: app)
        reveal(app.buttons["clearDrawing"], app: app)
        XCTAssertTrue(app.buttons["clearDrawing"].isEnabled, "Saved strokes should survive relaunch")
        tap(app.buttons["clearDrawing"], app: app)
        app.buttons["清空画纸"].tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: app.buttons["clearDrawing"])
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed)
        tap(app.buttons["undoDrawing"], app: app)
        XCTAssertTrue(app.buttons["clearDrawing"].isEnabled)
        capture("drawing-restored", app: app)
        openAndDismissShareSheet(app)
        XCTAssertTrue(app.buttons["clearDrawing"].isEnabled)
    }

    @MainActor func testInformationAndContactOptions() {
        let app = XCUIApplication()
        launch(app)
        for title in ["关于作者", "给爸爸妈妈的话"] {
            openInformation(title, app: app)
            XCTAssertTrue(app.buttons["privacyPolicy"].exists)
            tap(app.buttons["openFeedback"], app: app)
            let submit = app.buttons["submitFeedback"]
            XCTAssertTrue(submit.waitForExistence(timeout: 5))
            XCTAssertFalse(submit.isEnabled)
            XCTAssertTrue(app.buttons["addScreenshot"].exists)
            XCTAssertTrue(app.textFields["feedbackEmail"].exists)
            capture("feedback-form", app: app)
            let content = app.descendants(matching: .any)["feedbackContent"].firstMatch
            tap(content, app: app)
            content.typeText("Feedback")
            XCTAssertTrue(submit.isEnabled)
            tap(app.buttons["closeFeedback"], app: app)
            tap(app.buttons["完成"], app: app)
        }
    }

    @MainActor func testDrawingControlsWithAccessibilityTextSize() {
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        launch(app)
        navigate("drawing", app: app)
        selectPen(app)
        openAndDismissShareSheet(app)
    }

    @MainActor private func selectPen(_ app: XCUIApplication) {
        let toolbox = app.buttons["画笔、颜色和粗细"]
        let collapsed = toolbox.exists && !app.buttons["drawingToolpen"].exists
        if collapsed { tap(toolbox, app: app) }
        tap(app.buttons["drawingToolpen"], app: app)
        if collapsed { tap(toolbox, app: app) }
    }

    @MainActor func testFullscreenDrawingShareInLandscape() {
        let app = XCUIApplication()
        launch(app)
        navigate("drawing", app: app)
        tap(app.buttons["drawingFullscreen"], app: app)
        XCTAssertTrue(app.buttons["退出全屏"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: app.buttons["shareDrawing"])
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        openAndDismissShareSheet(app)
        tap(app.buttons["退出全屏"], app: app)
        XCTAssertTrue(app.buttons["nav-home"].waitForExistence(timeout: 5))
    }

    @MainActor private func openAndDismissShareSheet(_ app: XCUIApplication) {
        tap(app.buttons["shareDrawing"], app: app)
        let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["关闭", "Close"])).firstMatch
        let activities = app.otherElements["ActivityListView"]
        XCTAssertTrue(close.waitForExistence(timeout: 8) || activities.exists, app.debugDescription)
        capture("system-share", app: app)
        if close.exists { close.tap() } else { activities.swipeDown() }
        XCTAssertTrue(app.buttons["shareDrawing"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shareDrawing"].isEnabled)
    }

    @MainActor private func navigate(_ area: String, app: XCUIApplication) {
        let destination = app.buttons["nav-\(area)"]
        tap(destination.exists ? destination : app.buttons["subject-\(area)"], app: app)
    }
    @MainActor private func openInformation(_ title: String, app: XCUIApplication) {
        if app.buttons["nav-more"].exists { app.buttons["nav-more"].tap() }
        tap(app.buttons[title].firstMatch, app: app)
    }
    @MainActor private func openGame(_ id: String, search: String, app: XCUIApplication) {
        navigate("games", app: app)
        setGameSearch(search, app: app)
        tap(app.buttons["game-\(id)"], app: app)
        XCTAssertTrue(app.staticTexts["activityPrompt"].waitForExistence(timeout: 5))
    }
    @MainActor private func setGameSearch(_ query: String, app: XCUIApplication) {
        let field = app.textFields["gameSearch"]
        reveal(field, app: app)
        if app.buttons["清除搜索"].exists { tap(app.buttons["清除搜索"], app: app) }
        field.tap()
        field.typeText(query)
    }
    @MainActor private func subjectFilter(_ title: String, app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH %@)", title, "nav-")).firstMatch
    }
    @MainActor private func gameCount(app: XCUIApplication) -> Int {
        let status = app.staticTexts["gameFilterStatus"]
        reveal(status, app: app)
        return Int(status.label.components(separatedBy: " ").first ?? "") ?? -1
    }
    @MainActor private func assertGameCount(_ expected: Int, app: XCUIApplication) {
        let status = app.staticTexts["gameFilterStatus"]
        reveal(status, app: app)
        let predicate = NSPredicate(format: "label BEGINSWITH %@", "\(expected) 个小游戏")
        expectation(for: predicate, evaluatedWith: status)
        waitForExpectations(timeout: 5)
    }
    @MainActor private func tap(_ element: XCUIElement, app: XCUIApplication) {
        reveal(element, app: app)
        XCTAssertTrue(element.exists && element.isHittable, element.debugDescription)
        element.tap()
    }
    @MainActor private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        if element.exists && element.isHittable { return }
        for attempt in 0..<16 {
            let scrolls = app.scrollViews.allElementsBoundByIndex.filter { $0.isHittable }
            let frame = element.exists ? element.frame : .zero
            let aligned = scrolls.filter { frame == .zero || ($0.frame.minX <= frame.midX && $0.frame.maxX >= frame.midX) }
            guard let scroll = (aligned.isEmpty ? scrolls : aligned).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { break }
            let towardTop = frame != .zero ? frame.midY < scroll.frame.midY : attempt >= 10
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: towardTop ? 0.25 : 0.8))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: towardTop ? 0.8 : 0.25))
            start.press(forDuration: 0.05, thenDragTo: end)
            if element.exists && element.isHittable { return }
        }
    }
    @MainActor private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
