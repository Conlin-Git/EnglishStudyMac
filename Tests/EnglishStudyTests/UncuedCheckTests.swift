import XCTest
@testable import EnglishStudy

final class UncuedCheckTests: XCTestCase {
    private func mistake(_ skill: String, prompt: String) -> StudyQuestion {
        var q = StudyQuestion()
        q.skill = skill
        q.prompt = prompt
        q.passage = "An original school passage about " + prompt
        q.options = ["one", "two", "three", "four"]
        q.answer = "B"
        q.studentAnswer = "A"
        q.confirmed = true
        return q
    }

    func testMixesSkillsAndExcludesIssuedSeenAndAliasedPassages() throws {
        let first = mistake("范围限定", prompt: "a garden")
        let another = mistake("范围限定", prompt: "a gallery")
        let tense = mistake("时态", prompt: "a ball game")
        var data = StudyData(questions: [first, another, tense])
        let pool = UncuedCheck.plan(in: data, history: data)
        XCTAssertEqual(pool.count, 2)
        XCTAssertEqual(Set(pool.map { $0.root.skill }), ["范围限定", "时态"])
        let issued = pool[0]
        var printed = issued.question
        printed.id = UUID() // The same text printed under another question ID.
        data.questions.append(printed)
        data.paperSheets = [PracticeSheet(entries: [PaperEntry(parentID: first.id, questionID: printed.id)])]
        XCTAssertFalse(UncuedCheck.plan(in: data, history: data).contains { $0.question.passage == issued.question.passage })
        let rejectedView = UUID()
        XCTAssertFalse(UncuedCheck.open(issued, viewID: rejectedView, uncued: true, in: &data))
        for item in StudyPlanner.variants(for: first, in: data) {
            var historical = item
            historical.id = UUID()
            historical.confirmed = false
            historical.studentAnswer = "A"
            data.questions.append(historical)
        }
        XCTAssertEqual(UncuedCheck.plan(in: data, history: data).map(\.root.id), [tense.id])
        data.questions.removeAll { $0.id == tense.id }
        XCTAssertTrue(UncuedCheck.plan(in: data, history: data).isEmpty)
    }

    @MainActor func testAbandonedQuestionRemainsSeenAcrossReopenAndBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let location = folder.appendingPathComponent("first")
        let store = try StudyStore(root: location)
        try SampleBook.prepareProfile(store)
        let items = UncuedCheck.plan(in: store.learningData, history: store.data)
        let item = try XCTUnwrap(items.first)
        var data = store.data
        XCTAssertTrue(UncuedCheck.open(item, viewID: UUID(), uncued: false, in: &data))
        try store.commit(data)
        let reopened = try StudyStore(root: location)
        XCTAssertTrue(reopened.data.attempts.isEmpty)
        let backup = folder.appendingPathComponent("backup")
        try reopened.backup(to: backup)
        let restored = try StudyStore(root: folder.appendingPathComponent("restore"))
        try restored.restore(from: backup)
        let available = UncuedCheck.plan(in: restored.learningData, history: restored.data)
        XCTAssertFalse(available.contains { StudyMaterial($0.question).body == StudyMaterial(item.question).body })
    }

    func testBlindRecordedOnlyForFirstViewAndReportKeepsGuessSeparate() throws {
        var data = StudyData(questions: [mistake("范围限定", prompt: "a radio")])
        let item = try XCTUnwrap(UncuedCheck.plan(in: data, history: data).first)
        let presentation = UUID()
        XCTAssertTrue(UncuedCheck.open(item, viewID: presentation, uncued: true, in: &data))
        XCTAssertFalse(UncuedCheck.open(item, viewID: UUID(), uncued: true, in: &data))
        XCTAssertNil(UncuedCheck.submit(item, viewID: UUID(), response: "B", guessed: false, in: &data))
        let saved = try XCTUnwrap(UncuedCheck.submit(item, viewID: presentation, response: item.question.answer, guessed: true, in: &data))
        XCTAssertEqual(saved.mode, UncuedCheck.mode)
        XCTAssertTrue(saved.correct && saved.guessed && !saved.hinted)
        XCTAssertNil(UncuedCheck.submit(item, viewID: presentation, response: "B", guessed: false, in: &data))
        XCTAssertEqual(UncuedCheck.observations(in: data, since: .distantPast).map(\.id), [saved.id])
        data.attempts[0].mode = "客户端"
        XCTAssertTrue(UncuedCheck.observations(in: data, since: .distantPast).isEmpty)
        data.attempts[0].mode = UncuedCheck.mode
        data.questions[data.questions.count - 1].confirmed = false
        XCTAssertTrue(UncuedCheck.observations(in: data, since: .distantPast).isEmpty)
    }

    func testSkippedAndFailedItemsLeaveOneUnseenMaterialForTheDelayedCheck() throws {
        let now = Date()
        for wrong in [true, false] {
            var root = mistake("时态", prompt: "a camera")
            root.correctedAt = now.addingTimeInterval(-86400)
            var data = StudyData(questions: [root])
            let source = StudyPlanner.variants(for: root, in: data).filter(UncuedCheck.uncuedText)
            XCTAssertEqual(source.count, 2)
            let initial = try XCTUnwrap(UncuedCheck.plan(in: data, history: data, now: now).first)
            let last = try XCTUnwrap(source.first(where: { $0.id != initial.id }))
            let cached = PlannedExercise(root: root, question: last, fresh: true)
            let token = UUID()
            XCTAssertTrue(UncuedCheck.open(initial, viewID: token, uncued: true, in: &data, now: now))
            if wrong {
                XCTAssertNotNil(UncuedCheck.submit(initial, viewID: token, response: "an error", guessed: false, in: &data, now: now))
            }
            var older = mistake("时态", prompt: "a second camera")
            older.correctedAt = StudyPlanner.nextDay(now, -20)
            data.questions.insert(older, at: 0)
            let sibling = try XCTUnwrap(StudyPlanner.variants(for: older, in: data).first { $0.materialID == last.materialID })
            let olderEntry = PlannedExercise(root: older, question: sibling, fresh: true)
            XCTAssertFalse(UncuedCheck.open(olderEntry, viewID: UUID(), uncued: true, in: &data, now: now))
            XCTAssertTrue(UncuedCheck.plan(in: data, history: data, now: now).isEmpty)
            XCTAssertFalse(UncuedCheck.open(cached, viewID: UUID(), uncued: true, in: &data, now: now))
            let later = StudyPlanner.nextDay(now, 7)
            XCTAssertEqual(UncuedCheck.plan(in: data, history: data, now: later).first?.question.materialID, last.materialID)
            XCTAssertTrue(UncuedCheck.open(cached, viewID: UUID(), uncued: true, in: &data, now: later))
        }
    }

    func testTeacherLabelsEmbeddedInTheTextStayInCoachedPractice() {
        var q = mistake("范围限定", prompt: "Choose the best-supported claim.")
        XCTAssertTrue(UncuedCheck.uncuedText(q))
        q.passage = "范围限定练习"
        XCTAssertFalse(UncuedCheck.uncuedText(q))
        q.passage = "Use the simple present. Each jar ___ (have) a label."
        XCTAssertFalse(UncuedCheck.uncuedText(q))
        q.passage = "Which verb form best expresses the order of the two past events?"
        XCTAssertFalse(UncuedCheck.uncuedText(q))
        q.passage = "Hint: Focus on the relative clause."
        XCTAssertFalse(UncuedCheck.uncuedText(q))
    }

    func testOldRecordsDecodeAndDailyCapApplies() throws {
        let old = mistake("范围限定", prompt: "a museum")
        let encoded = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("firstPracticeView"))
        let original = try JSONDecoder().decode(StudyQuestion.self, from: encoded)
        XCTAssertNil(original.firstPracticeView)
        var data = StudyData(questions: [original])
        let item = try XCTUnwrap(UncuedCheck.plan(in: data, history: data).first)
        let viewID = UUID()
        XCTAssertTrue(UncuedCheck.open(item, viewID: viewID, uncued: true, in: &data))
        data.attempts = (0..<StudyPlanner.dailyLimit).map { _ in Attempt(questionID: UUID(), parentID: original.id) }
        XCTAssertTrue(UncuedCheck.plan(in: data, history: data).isEmpty)
        XCTAssertNil(UncuedCheck.submit(item, viewID: viewID, response: "A", guessed: false, in: &data))
    }
}
