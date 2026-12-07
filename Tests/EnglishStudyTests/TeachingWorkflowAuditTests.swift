import XCTest
@testable import EnglishStudy

final class TeachingWorkflowAuditTests: XCTestCase {
    func testGrammarDraftWithNoAnswerSpaceCannotPassEditorialReview() {
        var q = StudyQuestion(number: "56", kind: "语法填空", passage: "",
            prompt: "Mia walked home yesterday.", answer: "walked", explanation: "yesterday 表示过去。",
            skill: "一般过去时", origin: "原创")
        q.quality = QuestionQualityRecord()
        let hasGapIssue = { (q: StudyQuestion) in
            QuestionQuality.issues(q, in: StudyData()).contains { $0.contains("空位") }
        }
        XCTAssertTrue(hasGapIssue(q))
        q.prompt = "Mia ___ (walk) home yesterday."
        XCTAssertFalse(hasGapIssue(q))
        q.passage = "Mia [56] (walk) home yesterday."
        q.prompt = "Complete the passage."
        XCTAssertFalse(hasGapIssue(q))
    }

    @MainActor func testAbsenceAloneDoesNotAskForAnAnswerSheet() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try StudyStore(root: folder)
        var exam = Exam(name: "十二月月考")
        exam.score = ExamScore(absent: true, lines: [], source: "班级考勤")
        XCTAssertTrue(store.update { $0.exams.append(exam) })
        guard case .absentOnly = StudentStart.assess(store.learningData, coverage: store.coverageCounts)
        else { return XCTFail("仅登记缺考的卷没有应有题号，却被要求核对试卷") }
    }

    func testMixedPracticeDayFitsTheAvailableModality() throws {
        let exam = Exam(name: "校内考试")
        for (kind, skill, action) in [("听力","听力改口","原音"),("应用文写作","任务要点","批注")] {
            let q = StudyQuestion(examID: exam.id, number: "1", kind: kind, passage: "",
                prompt: "Independent task", studentAnswer: "first try", answer: "teacher's notes",
                skill: skill, confirmed: true, manualWrong: true)
            let plan = StudyWeek(data:StudyData(exams:[exam], questions:[q]))
            let mixed = try XCTUnwrap(plan.days.first { $0.id == 5 })
            XCTAssertTrue(mixed.action.contains(action))
            XCTAssertFalse(mixed.action.contains("陌生材料小测"))
            XCTAssertFalse(plan.days.contains { $0.action.contains("这道题的线索：") })
        }
    }
}
