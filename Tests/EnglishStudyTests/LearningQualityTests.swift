import XCTest

@testable import EnglishStudy

final class LearningQualityTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_650_000_000)
    private func paper(_ shift: Int) -> Exam {
        Exam(name: "考试 " + String(shift), date: StudyPlanner.nextDay(base, shift))
    }
    private func question(
        _ paper: Exam, stem: String, passage: String, key: String = "B", response: String = "A", skill: String = "范围限定"
    ) -> StudyQuestion {
        var q = StudyQuestion(
            examID: paper.id, number: "21", kind: "阅读理解", passage: passage, prompt: stem,
            options: ["First", "Second", "Third", "Fourth"], studentAnswer: response, answer: key, skill: skill,
            confirmed: true)
        q.correctedAt = paper.date
        return q
    }

    func testDistinctEvidenceStrengthAndAllScoredAnswers() throws {
        let papers = [paper(0), paper(1), paper(2)]
        let repeated = question(papers[0], stem: "Who may enter?", passage: "Only members may enter.")
        var duplicate = repeated
        duplicate.id = UUID()
        duplicate.number = "25"
        var repeatedNext = repeated
        repeatedNext.id = UUID()
        repeatedNext.examID = papers[1].id
        var correct = question(papers[2], stem: "Which group?", passage: "All visitors can walk here.", response: "B")
        correct.cause = "自我猜测"
        var d = StudyData(exams: papers, questions: [repeated, duplicate, repeatedNext, correct])
        var e = try XCTUnwrap(WeaknessAnalysis.profile(d).first)
        XCTAssertEqual(e.items.count, 3)
        XCTAssertEqual(e.repeatedRows, 1)
        XCTAssertEqual(e.distinctItems, 2)
        XCTAssertEqual(e.wrongExamCount, 2)
        XCTAssertEqual(e.independentWrongMaterials, 1)
        XCTAssertFalse(e.crossExam)
        let different = question(
            papers[2], stem: "Which ticket applies?", passage: "Families need a separate ticket on Fridays.")
        d.questions.append(different)
        e = try XCTUnwrap(WeaknessAnalysis.profile(d).first)
        XCTAssertTrue(e.crossExam)
        XCTAssertEqual(e.wrong.count, 3)
        XCTAssertEqual(e.items.count, 4)
        XCTAssertEqual(e.level, "多份卷有独立失分证据")
    }

    func testReprintedPaperDoesNotSupplyIndependentMistakeEvidence() throws {
        let a = paper(0)
        let b = paper(1)
        let c = paper(2)
        let x = question(a, stem: "Where?", passage: "Only villagers may use the well.")
        let y = question(a, stem: "When?", passage: "Doors open before noon on Sundays.")
        let knownCorrect = question(
            a, stem: "What was offered?", passage: "Only a few pupils received maps.", response: "B")
        var repeated = x
        repeated.id = UUID()
        repeated.examID = b.id
        var wrongAfterCorrect = knownCorrect
        wrongAfterCorrect.id = UUID()
        wrongAfterCorrect.examID = c.id
        wrongAfterCorrect.studentAnswer = "A"
        let data = StudyData(exams: [a, b, c], questions: [x, y, knownCorrect, repeated, wrongAfterCorrect])
        let e = try XCTUnwrap(WeaknessAnalysis.profile(data).first)
        XCTAssertEqual(e.wrongExamCount, 3)
        XCTAssertEqual(e.independentWrongExamCount, 1)
        XCTAssertFalse(e.crossExam)
    }
    func testExplicitSkillAliasesPreserveGranularityAndFocus() throws {
        let a = paper(0)
        let b = paper(1)
        let first = question(
            a, stem: "What is implied?", passage: "She checked her compass twice before leaving.", skill: "阅读理解 ／ 阅读 推断"
        )
        let second = question(
            b, stem: "What can be inferred?", passage: "Tom brought a second torch on this trip.", skill: "推理判断")
        let narrow = question(
            b, stem: "What is the writer’s attitude?", passage: "The result delighted the author.", skill: "作者态度推断")
        var range = first
        range.skill = "阅读 / 范围与程度限定"
        XCTAssertEqual(WeaknessAnalysis.skill(of: range), "范围限定")
        let d = StudyData(exams: [a, b], questions: [first, second, narrow])
        let rows = WeaknessAnalysis.profile(d)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.id, "推理判断")
        XCTAssertEqual(rows.first?.wrong.count, 2)
        let selected = StudyPlanner.makePlan(d, now: StudyPlanner.nextDay(base, 7), limit: 5, focusID: first.id)
        XCTAssertTrue(selected.contains { $0.root.id == second.id })
        XCTAssertFalse(selected.contains { $0.root.id == narrow.id })
        XCTAssertEqual(first.skill, "阅读理解 ／ 阅读 推断")
    }

    func testCauseRequiresExplicitVerificationAndWrongOnlyLimits() throws {
        let e = paper(0)
        var q = question(e, stem: "Choose one.", passage: "Only two places remain.")
        q.cause = "忽略范围"
        var d = StudyData(exams: [e], questions: [q])
        var r = try XCTUnwrap(WeaknessAnalysis.profile(d).first)
        XCTAssertTrue(r.causes.isEmpty)
        XCTAssertTrue(r.margin.contains("全为错答"))
        d.questions[0].causeConfirmed = true
        r = try XCTUnwrap(WeaknessAnalysis.profile(d).first)
        XCTAssertEqual(r.causes.first?.0, "忽略范围")
        XCTAssertTrue(r.lesson.steps.joined().contains("忽略范围"))
        XCTAssertTrue(r.lesson.transferCheck.contains("7 天"))
        d.questions[0].skill = "阅读理解"
        r = try XCTUnwrap(WeaknessAnalysis.profile(d).first)
        XCTAssertFalse(r.detailed)
        XCTAssertFalse(r.wrong.isEmpty)
        XCTAssertTrue(r.lesson.steps.joined().contains("细分"))
        d.questions[0].kind = "读后续写"
        d.questions[0].manualWrong = nil
        XCTAssertTrue(WeaknessAnalysis.profile(d).isEmpty)
        XCTAssertEqual(WeaknessAnalysis.pendingReview(d).map(\.id), [q.id])
    }

    func testNoveltyUsesTargetWordBodyAndPriorChronology() {
        let e = paper(0)
        var q = question(
            e, stem: "What does the word ‘adapt’ mean here?", passage: "Mira learnt to adapt to her new schedule.",
            skill: "词义推断")
        q.materialID = "publisher/one"
        var copy = q
        copy.id = UUID()
        copy.materialID = "other"
        copy.passage = "Mira learnt to adapt to her new schedule!"
        var lexical = q
        lexical.id = UUID()
        lexical.passage = "New surroundings can change a bird's behaviour."
        XCTAssertTrue(StudyMaterial(q).aliases.contains("word/adapt"))
        var history = MaterialHistory()
        history.add(StudyMaterial(q))
        XCTAssertTrue(history.contains(StudyMaterial(copy)))
        XCTAssertTrue(history.contains(StudyMaterial(lexical)))
        lexical.skill = "范围限定"
        lexical.prompt = "What is reported about birds?"
        lexical.materialID = "new"
        XCTAssertFalse(history.contains(StudyMaterial(lexical)))
        var later = q
        later.id = UUID()
        later.examID = nil
        later.correctedAt = StudyPlanner.nextDay(base, 5)
        var attempt = Attempt(questionID: lexical.id, parentID: q.id)
        lexical.origin = "试卷"
        lexical.studentAnswer = ""
        lexical.parentID = nil
        later.passage = lexical.passage
        later.prompt = lexical.prompt
        later.materialID = lexical.materialID
        attempt.date = StudyPlanner.nextDay(base, 2)
        attempt.isTransfer = true
        attempt.materialID = StudyPlanner.material(of: lexical)
        let d = StudyData(exams: [e], questions: [q, lexical, later], attempts: [attempt])
        XCTAssertTrue(StudyPlanner.firstTransfers(d).contains(attempt.id))
    }

    func testRecentLapseRestartsDelayedMasteryClock() throws {
        let e = paper(0)
        let q = question(e, stem: "Who is affected?", passage: "Only members who joined in June received a map.")
        var d = StudyData(exams: [e], questions: [q])
        func put(_ question: StudyQuestion, day: Int, correct: Bool) {
            if !d.questions.contains(where: { $0.id == question.id }) { d.questions.append(question) }
            var a = Attempt(questionID: question.id, parentID: q.id)
            a.date = StudyPlanner.nextDay(base, day)
            a.materialID = StudyPlanner.material(of: question)
            a.isTransfer = q.id != question.id
            a.correct = correct
            d.attempts.append(a)
        }
        let bank = OfflineExercise.all.filter { $0.matches(q) }.map { $0.question(for: q) }
        put(q, day: 10, correct: false)
        put(bank[0], day: 11, correct: true)
        put(bank[1], day: 12, correct: true)
        XCTAssertFalse(StudyPlanner.status(for: q, in: d, now: StudyPlanner.nextDay(base, 15)).mastered)
        put(bank[2], day: 17, correct: true)
        XCTAssertTrue(StudyPlanner.status(for: q, in: d, now: StudyPlanner.nextDay(base, 18)).mastered)
    }

    func testWithdrawnBundledVariantNeverReappears() throws {
        let e = paper(0)
        let q = question(paper(0), stem: "Who?", passage: "Only members can attend.")
        var d = StudyData(exams: [e], questions: [q])
        var draft = try XCTUnwrap(StudyPlanner.variants(for: q, in: d).first)
        try QuestionQuality.withdraw(&draft, reason: "需复核试题")
        d.questions.append(draft)
        XCTAssertFalse(StudyPlanner.variants(for: q, in: d).contains { $0.id == draft.id })
        let stale = PlannedExercise(root: q, question: draft, fresh: true)
        XCTAssertNil(
            StudyPlanner.record(
                stale, response: "A", hinted: false, guessed: false, manualCorrect: nil, onPaper: true, into: &d))
        var judged = Attempt(questionID: draft.id, parentID: q.id)
        judged.date = base
        judged.isTransfer = true
        d.attempts.append(judged)
        XCTAssertFalse(StudyPlanner.firstTransfers(d).contains(judged.id))
    }

    func testCatalogAnswersAndDisambiguatingConditions() throws {
        XCTAssertEqual(OfflineExercise.all.count, 33)
        XCTAssertEqual(Set(OfflineExercise.all.map(\.key)).count, OfflineExercise.all.count)
        for item in OfflineExercise.all {
            XCTAssertFalse(item.reason.isEmpty)
            if !item.options.isEmpty {
                XCTAssertTrue(item.options.indices.map(optionLabel).contains(item.answer))
                XCTAssertEqual(Set(item.options.map(StudyMaterial.normalized)).count, item.options.count)
            }
        }
        for key in ["agree-label-v2", "agree-notes-v2", "agree-key-v2"] {
            XCTAssertTrue(try XCTUnwrap(OfflineExercise.all.first { $0.key == key }).prompt.contains("simple present"))
        }
        let bridge = try XCTUnwrap(OfflineExercise.all.first { $0.key == "nf-built-v2" })
        XCTAssertTrue(bridge.prompt.contains("one word"))
        XCTAssertEqual(bridge.answer, "built")
        let bus = try XCTUnwrap(OfflineExercise.all.first { $0.key == "tense-left-v2" })
        XCTAssertEqual(bus.options[2], "had left")
        XCTAssertEqual(bus.answer, "C")
    }
}
