import XCTest

@testable import EnglishStudy

final class TeachingReviewTests: XCTestCase {
    private func root(kind: String, skill: String) -> StudyQuestion {
        StudyQuestion(number: "31", kind: kind, passage: "Original school passage.",
            prompt: "What is the answer?", options: ["One", "Two"], studentAnswer: "A", answer: "B",
            skill: skill, confirmed: true)
    }

    func testReviewedAnswerSheetGradesThroughTheStudentAnswerPath() throws {
        let responses = [
            "scope-library":"B", "scope-bikes":"C", "scope-night":"A",
            "link-poster":"D", "link-bird-v2":"A", "link-lamp":"B",
            "detail-repair":"C", "detail-route":"B", "detail-garden":"D",
            "infer-map":"B", "infer-bell":"C", "infer-notes":"A",
            "nf-purpose":"to reach", "nf-enjoy":"repairing", "nf-built-v2":"built",
            "tense-left-v2":"C", "tense-visit-v2":"visited", "tense-known":"have known",
            "agree-label-v2":"has", "agree-notes-v2":"belong", "agree-key-v2":"is",
            "context-borrow":"B", "context-trail":"C", "context-seed":"A",
            "reading-seed-trial":"C", "reading-box-return":"A", "cloze-programme":"B",
            "agree-list":"C", "agree-boxes":"D", "gap-tree-photo":"C", "gap-seed-labels":"E",
            "word-sparse":"B", "word-diversion":"D"
        ]
        XCTAssertEqual(Set(responses.keys), Set(OfflineExercise.all.map(\.key)))
        let original = root(kind: "阅读理解", skill: "推理判断")
        for item in OfflineExercise.all {
            let reply = try XCTUnwrap(responses[item.key])
            let q = item.question(for: original)
            XCTAssertTrue(q.accepts(reply), item.key)
            for i in q.options.indices where optionLabel(i) != reply {
                XCTAssertFalse(q.accepts(optionLabel(i)), item.key)
            }
        }
    }

    func testTwoContextualAgreementQuestionsAndSevenSentenceChoices() {
        for (kind, skill, optionCount) in [("语法填空", "主谓一致", 4), ("七选五", "句间衔接", 7)] {
            let original = root(kind: kind, skill: skill)
            let d = StudyData(questions: [original])
            let viable = StudyPlanner.variants(for: original, in: d)
                .filter { $0.options.count == optionCount && UncuedCheck.uncuedText($0) }
            XCTAssertGreaterThanOrEqual(viable.count, 2, skill)
            XCTAssertGreaterThanOrEqual(Set(viable.map { StudyMaterial($0).body }).count, 2, skill)
            XCTAssertFalse(UncuedCheck.plan(in: d, history: d).isEmpty, skill)
        }
    }

    func testOldGeneralInferenceIsReadableButOnlyWordInterpretationCountsForWordMeaning() throws {
        let original = root(kind: "阅读理解", skill: "词义猜测")
        let old = try XCTUnwrap(OfflineExercise.all.first { $0.key == "infer-map" }).question(for: original)
        var a = Attempt(questionID: old.id, parentID: original.id, response: "B", correct: true)
        a.date = StudyPlanner.nextDay(original.correctedAt, 1)
        a.isTransfer = true
        a.materialID = StudyPlanner.material(of: old)
        a.reflection = PracticeReflection(evidence: "手机没电后，Lena 准备了纸地图。", nextAction: "")
        let d = StudyData(questions: [original, old], attempts: [a])
        let pool = StudyPlanner.variants(for: original, in: d)
        XCTAssertEqual(Set(pool.map(\.materialID)), ["offline.word-sparse", "offline.word-diversion"])
        XCTAssertEqual(Set(pool.compactMap(StudyMaterial.lexicalTarget)), ["sparse", "diversion"])
        XCTAssertFalse(QuestionQuality.countsAsLearningEvidence(a, data: d))
        XCTAssertEqual(StudyPlanner.status(for: original, in: d, now: a.date).successes, 0)
        XCTAssertEqual(PracticeCorrection.entry(a.id, in: d)?.attempt, a)
        XCTAssertTrue(d.attempts.first?.correct == true)
        var uncertain = original
        uncertain.skill = "疑似词义猜测"
        XCTAssertNil(WeaknessAnalysis.skill(of: uncertain))
        var general = original
        general.skill = "推理判断"
        XCTAssertTrue(StudyPlanner.variants(for: general, in: d).contains { $0.materialID == old.materialID })
    }

    func testGuidanceReflectsWhatTheStudentActuallyDid() throws {
        let base = root(kind: "阅读理解", skill: "范围限定")
        func guide(_ key: String) throws -> CorrectionGuide {
            let item = try XCTUnwrap(OfflineExercise.all.first { $0.key == key })
            return CorrectionGuide.forQuestion(item.question(for: base))
        }
        XCTAssertTrue(try guide("link-lamp").action.contains("连接词"))
        XCTAssertTrue(try guide("gap-tree-photo").action.contains("选句"))
        XCTAssertTrue(try guide("nf-purpose").evidence.contains("谓语"))
        XCTAssertTrue(try guide("tense-known").action.contains("时间"))
        XCTAssertTrue(try guide("agree-list").action.contains("中心词"))
        XCTAssertTrue(try guide("word-sparse").action.contains("释义"))
        let cases = [("听力","说话人态度","原音","播放次数"),
                     ("读后续写","人物动机","改写","段首"),
                     ("应用文写作","任务要点","改写","交际目的")]
        for (kind, skill, during, next) in cases {
            var q = root(kind: kind, skill: skill)
            q.manualWrong = true
            let row = try XCTUnwrap(WeaknessAnalysis.profile(StudyData(questions: [q])).first)
            XCTAssertTrue(row.lesson.steps.joined().contains(during))
            XCTAssertTrue(row.lesson.transferCheck.contains(next))
        }
    }
}
