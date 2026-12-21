import XCTest
@testable import KidSproutCore

final class ActivityTests: XCTestCase {
    func testRecentGamesAreKnownUniqueNewestFirstAndLimitedToThree() {
        let allowed = ["a", "b", "c", "d"]
        XCTAssertEqual(RecentActivityHistory.normalized(["gone", "b", "b", "a", "d", "c"], allowedIDs: allowed), ["b", "a", "d"])
        XCTAssertEqual(RecentActivityHistory.recording("c", in: ["b", "a", "c"], allowedIDs: allowed), ["c", "b", "a"])
        XCTAssertEqual(RecentActivityHistory.recording("gone", in: ["b", "a"], allowedIDs: allowed), ["b", "a"])
        XCTAssertEqual(RecentActivityHistory.normalized([], allowedIDs: allowed), [])
    }
    private func data(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent("shared/\(name).json"))
    }

    func testLearningPathStartsAtOneAndResumesAnOlderRecordWithoutASubject() throws {
        let curriculum = try Curriculum.decode(data("curriculum"))
        let start = LearningPath(curriculum: curriculum, progress: LearningProgress())
        XCTAssertEqual(start.steps.map { $0.lesson.subject }, [.numbers, .pinyin, .alphabet])
        XCTAssertEqual(start.recommendation()?.lesson, .number(1))
        XCTAssertEqual(start.recommendation()?.actionLabel, "开始学习 · 数字 1")
        XCTAssertEqual(start.homeRecommendation(lastSubject: .alphabet)?.lesson, .number(1))
        XCTAssertEqual(start.recommendation(preferring: .alphabet)?.lesson, .letter(curriculum.alphabet.letters[0]))

        let legacy = Data(#"{"version":1,"learnedPinyin":["lesson-1","lesson-3"]}"#.utf8)
        let progress = try JSONDecoder().decode(LearningProgress.self, from: legacy)
        let path = LearningPath(curriculum: curriculum, progress: progress)
        XCTAssertEqual(path.homeRecommendation(lastSubject: .numbers)?.lesson, .pinyin(curriculum.pinyin.lessons[1]))
        XCTAssertEqual(path.recommendation()?.actionLabel, "继续学习 · 拼音第 2 课")
    }

    func testNumbersTeachZeroLastAndRespectPreviouslyLearnedValues() throws {
        let curriculum = try Curriculum.decode(data("curriculum"))
        var progress = LearningProgress()
        for value in Array(1...10) + [0] {
            let path = LearningPath(curriculum: curriculum, progress: progress)
            XCTAssertEqual(path.homeRecommendation(lastSubject: .numbers)?.lesson, .number(value))
            XCTAssertEqual(path.recommendation(preferring: .numbers)?.lesson, .number(value))
            progress.learnedNumbers.insert(value)
        }
        let legacy = Data(#"{"version":1,"learnedNumbers":[0,1,2,4],"lastNumber":0}"#.utf8)
        let saved = try JSONDecoder().decode(LearningProgress.self, from: legacy)
        let path = LearningPath(curriculum: curriculum, progress: saved)
        XCTAssertEqual(path.recommendation()?.actionLabel, "继续学习 · 数字 3")
    }

    func testLearningPathFillsGapsAndOffersRealReviewAfterAllSubjects() throws {
        let curriculum = try Curriculum.decode(data("curriculum"))
        var progress = LearningProgress()
        progress.learnedNumbers = [0, 2, 10]
        progress.learnedLetters = ["A", "C", "Z"]
        var path = LearningPath(curriculum: curriculum, progress: progress)
        XCTAssertEqual(path.recommendation()?.lesson, .number(1))
        XCTAssertEqual(path.homeRecommendation(lastSubject: .alphabet)?.lesson, .letter(curriculum.alphabet.letters[1]))
        XCTAssertEqual(path.recommendation(preferring: .alphabet)?.lesson, .letter(curriculum.alphabet.letters[1]))
        XCTAssertEqual(path.recommendation(preferring: .pinyin)?.lesson, .pinyin(curriculum.pinyin.lessons[0]))

        progress.learnedNumbers = Set(0...10)
        path = LearningPath(curriculum: curriculum, progress: progress)
        XCTAssertEqual(path.steps.first?.actionLabel, "复习 · 数字 1")
        XCTAssertEqual(path.recommendation(preferring: .numbers)?.lesson, .pinyin(curriculum.pinyin.lessons[0]))
        progress.learnedPinyin = Set(curriculum.pinyin.lessons.map(\.id))
        path = LearningPath(curriculum: curriculum, progress: progress)
        XCTAssertEqual(path.recommendation(preferring: .pinyin)?.lesson, .letter(curriculum.alphabet.letters[1]))

        progress.learnedLetters = Set(curriculum.alphabet.letters.map(\.id))
        path = LearningPath(curriculum: curriculum, progress: progress)
        XCTAssertTrue(path.steps.allSatisfy { $0.mode == .review })
        XCTAssertEqual(path.homeRecommendation(lastSubject: .pinyin)?.actionLabel, "复习 · 拼音第 1 课")
        XCTAssertEqual(path.recommendation()?.lesson, .number(1))
        XCTAssertEqual(path.recommendation(preferring: .alphabet)?.actionLabel, "复习 · 字母 A")
        XCTAssertEqual(path.recommendation(preferring: .pinyin)?.lesson, .pinyin(curriculum.pinyin.lessons[0]))
    }

    func testLearningPathIgnoresMissingSubjectsInNumbersOnlyCurriculum() throws {
        let numbers = (0...10).map { #"{"value":\#($0),"name":"数字"}"# }.joined(separator: ",")
        let curriculum = try Curriculum.decode(Data(#"{"schemaVersion":1,"brand":"萌呀","numbers":[\#(numbers)]}"#.utf8))
        let path = LearningPath(curriculum: curriculum, progress: LearningProgress())
        XCTAssertEqual(path.steps.count, 1)
        XCTAssertEqual(path.recommendation(preferring: .pinyin)?.lesson, .number(1))
    }

    func testFullCurriculumAndActivityBundlesDecodeAndValidate() throws {
        let curriculum = try Curriculum.decode(data("curriculum"))
        XCTAssertEqual(curriculum.pinyin.lessons.count, 14)
        XCTAssertEqual(curriculum.pinyin.items.count, 47)
        XCTAssertEqual(curriculum.alphabet.letters.count, 26)
        XCTAssertEqual(curriculum.memoryScenes.count, 88)
        XCTAssertEqual(curriculum.tracingTemplates.count, 37)
        let library = try ActivityLibrary.decode(data("activities"))
        XCTAssertEqual(library.games.count, 60)
        for subject in NativeSubject.allCases { XCTAssertEqual(library.games.filter { $0.subject == subject }.count, 20) }
        for game in library.games {
            XCTAssertEqual(game.sets.count, 8)
            for rounds in game.sets {
                var session = ActivitySession(rounds: rounds)
                for round in rounds {
                    if ["memory", "trace"].contains(round.mode) { XCTAssertTrue(session.completeInteraction()) }
                    else { XCTAssertEqual(session.submit(round.answer), .correct) }
                    XCTAssertFalse(session.claimReward())
                    XCTAssertTrue(session.advance())
                }
                XCTAssertTrue(session.completed)
                XCTAssertEqual(session.claimReward(), game.type != "trace")
                XCTAssertFalse(session.claimReward())
            }
        }
    }

    func testSelectionIsUnorderedButSequenceRequiresOrderAndRejectsDuplicateAnswers() throws {
        let library = try ActivityLibrary.decode(data("activities"))
        let select = try XCTUnwrap(library.games.first { $0.type == "number-between" }?.sets[0][0])
        var selected = ActivitySession(rounds: [select])
        XCTAssertEqual(selected.submit([select.answer[0], select.answer[0], select.answer[0]]), .incorrect)
        XCTAssertFalse(selected.advance())
        XCTAssertFalse(selected.completeInteraction())
        XCTAssertEqual(selected.submit(select.answer.reversed()), .correct)
        XCTAssertEqual(selected.submit(select.answer), .locked)
        XCTAssertTrue(selected.advance())
        XCTAssertTrue(selected.claimReward())
        let sequence = try XCTUnwrap(library.games.first { $0.type == "hop-pattern" }?.sets[0][0])
        var ordered = ActivitySession(rounds: [sequence])
        XCTAssertEqual(ordered.submit(sequence.answer.reversed()), .incorrect)
        XCTAssertEqual(ordered.submit(sequence.answer), .correct)
    }

    func testMemoryRequiresTwoDifferentMatchingCardsAndMismatchCanRetry() throws {
        let library = try ActivityLibrary.decode(data("activities"))
        let round = try XCTUnwrap(library.games.first { $0.type == "memory" }?.sets[0][0])
        var memory = MemoryGameState(round: round)
        let first = 0
        let wrong = try XCTUnwrap(round.choices.indices.first { round.choices[$0].match != round.choices[first].match })
        XCTAssertEqual(memory.flip(first), .revealed)
        XCTAssertEqual(memory.flip(first), .ignored)
        XCTAssertEqual(memory.flip(wrong), .mismatch)
        XCTAssertEqual(memory.flip(1), .ignored)
        memory.resetMismatch()
        XCTAssertTrue(memory.revealed.isEmpty)
        for match in Set(round.choices.compactMap(\.match)) {
            let pair = round.choices.indices.filter { round.choices[$0].match == match }
            XCTAssertEqual(memory.flip(pair[0]), .revealed)
            let result = memory.flip(pair[1])
            XCTAssertTrue(result == .matched || result == .completed)
            XCTAssertEqual(memory.flip(pair[0]), .ignored)
        }
        XCTAssertTrue(memory.completed)
        XCTAssertEqual(memory.matched.count, 6)
    }

    func testBalloonsKeepProgressAfterAnIncorrectTap() throws {
        let library = try ActivityLibrary.decode(data("activities"))
        let round = try XCTUnwrap(library.games.first { $0.type == "balloons" }?.sets[0][0])
        var sequence = SequenceGameState(round: round)
        XCTAssertEqual(sequence.tap("4"), .incorrect)
        XCTAssertEqual(sequence.nextValue, "1")
        XCTAssertEqual(sequence.tap("1"), .correct)
        XCTAssertEqual(sequence.tap("1"), .locked)
        XCTAssertEqual(sequence.nextValue, "2")
        for value in round.answer.dropFirst() { XCTAssertEqual(sequence.tap(value), .correct) }
        XCTAssertTrue(sequence.completed)
        XCTAssertNil(sequence.nextValue)
    }

    func testExtendedProgressRejectsUnknownLessonsLettersAndDates() throws {
        let source = Data(#"{"version":1,"learnedNumbers":[0,12],"learnedPinyin":["lesson-1","lesson-14","lesson-15","b"],"learnedLetters":["A","Z","a","AA"],"lastPinyin":"bad","lastLetter":"bad","visitDates":["2026-11-18","2026-02-30","bad"]}"#.utf8)
        let progress = try JSONDecoder().decode(LearningProgress.self, from: source).validated()
        XCTAssertEqual(progress.learnedPinyin, ["lesson-1", "lesson-14"])
        XCTAssertEqual(progress.learnedLetters, ["A", "Z"])
        XCTAssertEqual(progress.lastPinyin, "lesson-1")
        XCTAssertEqual(progress.lastLetter, "A")
        XCTAssertEqual(progress.visitDates, ["2026-11-18"])
        XCTAssertEqual(try JSONDecoder().decode(LearningProgress.self, from: JSONEncoder().encode(progress)), progress)
    }
}
