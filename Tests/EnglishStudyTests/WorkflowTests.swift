import XCTest
import AppKit
@testable import EnglishStudy

final class WorkflowTests: XCTestCase {
    func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("study-test-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        addTeardownBlock { try? FileManager.default.removeItem(at:url) }
        return url
    }
    @MainActor func testFromPaperToPracticeThenReopenAndRestore() async throws {
        let base = try temporary()
        let dir = base.appendingPathComponent("working")
        let store = try StudyStore(root:dir)
        XCTAssertEqual(store.data.sources.count,10)
        try SampleBook.prepare(store)
        let q = try XCTUnwrap(store.data.questions.first)
        XCTAssertTrue(q.isMistake)
        XCTAssertEqual(q.pageIDs.count,3)
        let items = StudyPlanner.makePlan(store.data)
        XCTAssertTrue(items.contains { $0.id == q.id })
        let unseen = try XCTUnwrap(items.first(where:{$0.fresh}))
        XCTAssertTrue(store.update {
            _ = StudyPlanner.record(unseen,response:unseen.question.answer,hinted:false,guessed:false,manualCorrect:nil,onPaper:false,into:&$0)
            $0.paperSheets = [PracticeSheet(entries:[PaperEntry(parentID:q.id,questionID:unseen.id)])]
        })
        XCTAssertTrue(try XCTUnwrap(store.data.attempts.first).correct)
        let reloaded = try StudyStore(root:dir)
        XCTAssertEqual(reloaded.data,store.data)
        let backup = base.appendingPathComponent("backup")
        try store.backup(to:backup)
        let another = try StudyStore(root:base.appendingPathComponent("restored"))
        try another.restore(from:backup)
        XCTAssertEqual(another.data,store.data)
        for pg in store.data.pages {XCTAssertEqual(try Data(contentsOf:store.fileURL(pg.file)), try Data(contentsOf:another.fileURL(pg.file)))}
        let dest = backup.appendingPathComponent("Assets").appendingPathComponent(store.data.pages[0].file)
        try Data("changed".utf8).write(to:dest)
        XCTAssertThrowsError(try another.restore(from:backup))
        XCTAssertEqual(another.data,store.data)
    }

    @MainActor func testImportReceiptsAndCorrection() async throws {
        let base=try temporary()
        let store=try StudyStore(root:base.appendingPathComponent("work"))
        try SampleBook.prepare(store)
        let p = store.data.pages[0]
        let url = store.fileURL(p.file)
        XCTAssertEqual(try store.importFile(url),p.file)
        XCTAssertEqual(try IntakeReader.count(url),1)
        XCTAssertGreaterThan(try IntakeReader.image(url,index:0,side:800).height,500)
        let candidates = IntakeReader.candidates(p.text)
        XCTAssertEqual(candidates.first?.number,"21")
        XCTAssertEqual(candidates.first?.options.count,4)
        XCTAssertEqual(IntakeReader.answerPairs(store.data.pages[1].text)["21"],"C")
        let item = try XCTUnwrap(StudyPlanner.makePlan(store.data).first)
        XCTAssertTrue(store.update { d in _ = StudyPlanner.record(item,response:"C",hinted:false,guessed:false,manualCorrect:nil,onPaper:true,into:&d) })
        XCTAssertFalse(try XCTUnwrap(store.data.attempts.first).correct)
        XCTAssertTrue(store.update { $0.questions[0].answer="C" })
        XCTAssertFalse(store.data.questions[0].isMistake)
        XCTAssertTrue(try XCTUnwrap(store.data.attempts.first).correct)
        XCTAssertFalse(store.data.questions[0].revisions.isEmpty)
        XCTAssertTrue(StudyPlanner.makePlan(store.data).isEmpty)
    }
    @MainActor func testPhotoOCROnRealRaster() async throws {
        let base=try temporary()
        let url=base.appendingPathComponent("card.png")
        try SampleBook.draw(["STUDENT ANSWER CARD","21. C","22. B"],to:url)
        let result = try IntakeReader.text(url,index:0,rectify:false)
        let pairs = IntakeReader.answerPairs(result)
        XCTAssertEqual(pairs["21"],"C",result)
        XCTAssertEqual(pairs["22"],"B",result)
    }
    func testAnswersAndQuestionDrafts() throws {
        XCTAssertTrue(matchesStudyAnswer("  traveled ","travelled|traveled"))
        XCTAssertFalse(matchesStudyAnswer("",""))
        var q = StudyQuestion()
        q.prompt="What did the survey show?"; q.studentAnswer="C"; q.answer="A"
        XCTAssertFalse(q.isMistake)
        q.confirmed=true
        XCTAssertTrue(q.isMistake)
        q.answer=""
        XCTAssertFalse(q.isMistake)
        let draft = "{\"passage\":\"New material\",\"prompt\":\"Which is true?\",\"options\":[\"a\",\"b\",\"c\",\"d\"],\"answer\":\"A\",\"explanation\":\"Because.\"}"
        XCTAssertEqual(try AuthoringModel.parse(draft,as:AuthoringModel.Draft.self).answer,"A")
        XCTAssertTrue(AuthoringText.scrub("考生号：123456789012").contains("已隐藏"))
    }
    @MainActor func testStaleWriterCanNotOverwrite() async throws {
        let base = try temporary()
        let first = try StudyStore(root:base), second = try StudyStore(root:base)
        XCTAssertTrue(first.update{$0.exams.append(Exam(name:"A"))})
        XCTAssertFalse(second.update{$0.exams.append(Exam(name:"B"))})
        XCTAssertEqual(try StudyStore(root:base).data.exams.map(\.name),["A"])
    }
}

extension WorkflowTests {
    @MainActor func testBatchCollectsAndRequiresConfirmation() async throws {
        let base = try temporary()
        let work = try StudyStore(root:base)
        try SampleBook.prepare(work)
        let exam = try XCTUnwrap(work.data.exams.first)
        var pages = work.data.pages
        for i in pages.indices {
            pages[i].text = try IntakeReader.text(work.fileURL(pages[i].file),index:0,rectify:false)
        }
        let drafts = IntakeDrafts.collect(exam:exam,pages:pages,existing:[])
        let q = try XCTUnwrap(drafts.first)
        XCTAssertEqual(drafts.count,1)
        XCTAssertEqual(q.pageIDs.count,3)
        XCTAssertEqual(q.options.count,4)
        XCTAssertEqual(q.studentAnswer,"C"); XCTAssertEqual(q.answer,"B")
        XCTAssertFalse(q.isMistake)
        var confirmed = q; confirmed.confirmed = true; confirmed.skill = "范围限定"
        confirmed.passage = work.data.questions[0].passage
        XCTAssertTrue(work.update{$0.questions = [confirmed]})
        XCTAssertEqual(StudyPlanner.makePlan(work.data).count,2)
        XCTAssertTrue(IntakeDrafts.collect(exam:exam,pages:pages,existing:work.data.questions).isEmpty)
        var duplicate = pages[0]; duplicate.id=UUID()
        XCTAssertTrue(IntakeDrafts.collect(exam:exam,pages:pages + [duplicate],existing:[]).isEmpty)
    }
}

extension WorkflowTests {
    @MainActor func testThreeExamProfileAndTargetedPractice() async throws {
        let store = try StudyStore(root:try temporary())
        try SampleBook.prepareProfile(store)
        let scope = store.data.questions.filter{$0.skill == "范围限定"}
        XCTAssertEqual(scope.count,4)
        XCTAssertEqual(scope.filter(\.isMistake).count,3)
        XCTAssertEqual(Set(scope.compactMap(\.examID)).count,3)
        let target = try XCTUnwrap(scope.first(where:{$0.isMistake}))
        let extra = try XCTUnwrap(StudyPlanner.extraExercise(for:target,in:store.data))
        XCTAssertEqual(extra.root.id,target.id)
        XCTAssertEqual(extra.question.skill,"范围限定")
        XCTAssertTrue(extra.fresh)
        let focused = StudyPlanner.makePlan(store.data,focusID:target.id)
        XCTAssertFalse(focused.isEmpty)
        XCTAssertTrue(focused.allSatisfy{$0.root.skill == "范围限定"})
        let profile = WeaknessAnalysis.profile(store.data)
        let top = try XCTUnwrap(profile.first)
        XCTAssertEqual(top.id,"范围限定")
        XCTAssertEqual(top.wrong.count,3)
        XCTAssertEqual(top.items.count,4)
        XCTAssertEqual(top.wrongExamCount,3)
        let firstCount = store.data.questions.count
        try SampleBook.prepareProfile(store)
        XCTAssertEqual(store.data.questions.count,firstCount)
    }
}
