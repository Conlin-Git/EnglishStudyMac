import XCTest
import PDFKit
@testable import EnglishStudy

final class PersonalPlanIntegrationTests: XCTestCase {
    @MainActor func isolatedStore() throws -> StudyStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:dir) }
        return try StudyStore(root:dir)
    }

    @MainActor func testConflictingKeyIsVisibleAndRemovedFromLearningUntilReconciled() async throws {
        let store = try isolatedStore()
        try SampleBook.prepare(store)
        let exam = try XCTUnwrap(store.data.exams.first)
        let root = try XCTUnwrap(store.data.questions.first)
        let variant = try XCTUnwrap(StudyPlanner.extraExercise(for:root,in:store.learningData))
        XCTAssertTrue(store.update { d in
            _ = StudyPlanner.record(variant,response:variant.question.answer,hinted:false,guessed:false,manualCorrect:nil,onPaper:false,into:&d)
        })
        var otherKey = try XCTUnwrap(store.data.pages.first{$0.role == "参考答案"})
        otherKey.id = UUID(); otherKey.text = "21. A"
        XCTAssertTrue(store.update { $0.pages.append(otherKey) })
        XCTAssertEqual(store.coverageCounts.conflict,1)
        XCTAssertTrue(store.data.questions.contains(where:{$0.isMistake}))
        XCTAssertTrue(WeaknessAnalysis.profile(store.learningData).isEmpty)
        XCTAssertTrue(StudyWeek(data:store.learningData).days.isEmpty)
        XCTAssertTrue(StudyPlanner.makePlan(store.learningData,focusID:root.id).isEmpty)
        XCTAssertEqual(store.data.attempts.count,1)
        XCTAssertTrue(store.learningData.attempts.isEmpty)
        let row = try XCTUnwrap(ExamCoverage.report(exam:exam,in:store.data).rows.first)
        XCTAssertTrue(row.canResolveConflict)
        XCTAssertTrue(store.update { $0.exams[0].coverageDecisions = [row.number:row.fingerprint] })
        XCTAssertEqual(store.learningData.attempts.count,1)
        XCTAssertEqual(store.coverageCounts.conflict,0)
        XCTAssertEqual(WeaknessAnalysis.profile(store.learningData).first?.id,"范围限定")
    }

    @MainActor func testPlanReopensPrintsAndUsesOnlyThisStudentsEvidence() async throws {
        let store=try isolatedStore()
        try SampleBook.prepareProfile(store)
        let week = StudyWeek(data:store.learningData)
        XCTAssertEqual(week.days.count,7); XCTAssertEqual(week.focuses.count,2)
        XCTAssertEqual(week.focuses.first?.evidence.id,"范围限定")
        let calendar=Calendar.current
        XCTAssertEqual(calendar.dateComponents([.day],from:week.days[0].date,to:week.days[6].date).day,6)
        XCTAssertTrue(week.focuses.allSatisfy { !$0.evidence.lesson.steps.isEmpty })
        let report = try XCTUnwrap(week.printable())
        let recovered = try XCTUnwrap(PDFDocument(data:XCTUnwrap(report.dataRepresentation())))
        let text = (0..<recovered.pageCount).compactMap { recovered.page(at:$0)?.string }.joined()
        XCTAssertTrue(text.contains("范围限定")); XCTAssertTrue(text.contains("回顾本周"))
        XCTAssertEqual(StudyWeek(data:try StudyStore(root:store.root).learningData).focuses.map(\.id),week.focuses.map(\.id))
    }

    func testOlderStudentRecordsKeepTheirEvidenceAndRequireCauseConfirmation() throws {
        var q=StudyQuestion()
        q.confirmed=true; q.prompt="Why?"; q.answer="A"; q.studentAnswer="B"
        q.skill="推理判断"; q.cause="误读语气"; q.causeConfirmed=true
        var raw=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(q)) as? [String:Any])
        raw.removeValue(forKey:"causeConfirmed"); raw.removeValue(forKey:"quality")
        let legacy=try JSONDecoder().decode(StudyQuestion.self,from:JSONSerialization.data(withJSONObject:raw))
        XCTAssertEqual(legacy.cause,"误读语气"); XCTAssertNil(legacy.causeConfirmed); XCTAssertTrue(legacy.isMistake)
        var data=StudyData(); data.questions=[legacy]
        XCTAssertTrue(WeaknessAnalysis.profile(data).first?.causes.isEmpty == true)
        let exam=try JSONDecoder().decode(Exam.self,from:JSONEncoder().encode(Exam(name:"旧版卷")))
        XCTAssertNil(exam.expectedNumbers)
    }
}

extension PersonalPlanIntegrationTests {
    @MainActor func testThirtyPaperLibraryKeepsEveryExpectedQuestionAndProducesAWeek() async throws {
        let store = try isolatedStore()
        var batch=StudyData()
        let labels=["范围限定","阅读推断","时态","细节定位"]
        for e in 0..<30 {
            var exam=Exam(name:"测试卷 \(e+1)")
            exam.expectedNumbers = (1...40).map(String.init)
            exam.date = Calendar.current.date(byAdding:.day,value:e-31,to:Date())!
            batch.exams.append(exam)
            for n in 1...40 {
                var q=StudyQuestion(examID:exam.id,number:String(n))
                q.prompt = "Which statement is true for case \(e)-\(n)?"
                q.passage = "Case \(e)-\(n), group \(n)."; q.options=["First claim","Second claim"]
                q.skill=labels[n % labels.count]; q.answer="A"; q.studentAnswer=n % 5 == 0 ? "B":"A"
                q.confirmed=true; q.correctedAt=exam.date
                batch.questions.append(q)
            }
        }
        let t = Date()
        try store.commit(batch)
        let model = StudyWeek(data:store.learningData)
        print("30 份、1200 个题号：核账、诊断、生成学习单耗时", Date().timeIntervalSince(t), "秒")
        XCTAssertEqual(store.coverageCounts.expected,1200)
        XCTAssertEqual(store.coverageCounts.verified,1200)
        XCTAssertEqual(store.coverageCounts.attention,0)
        XCTAssertEqual(store.coverageCounts.confirmedMistakes,240)
        XCTAssertEqual(model.days.count,7)
    }
}
