import Foundation
import PDFKit
import XCTest

@testable import EnglishStudy

final class LearningQA: XCTestCase {
  private let base = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_773_360_000))
  private func day(_ value: Int) -> Date {
    StudyPlanner.nextDay(base, value).addingTimeInterval(3600)
  }
  private func fixture() -> (StudyData, StudyQuestion) {
    let exam = Exam(name: "独立模拟 A 卷", date: base)
    var q = StudyQuestion(examID: exam.id, number: "21")
    q.prompt = "Which animal did Li see?"
    q.passage = "Li saw only the cat next door."
    q.options = ["A cat", "A bird"]
    q.answer = "A"
    q.studentAnswer = "B"
    q.skill = "范围限定"
    q.confirmed = true
    q.correctedAt = base
    return (StudyData(exams: [exam], questions: [q]), q)
  }

  func testL01ListeningCannotBeMasteredFromSilentReadingAlone() throws {
    var (data, q) = fixture()
    q.kind = "听力"
    data.questions = [q]
    let bad = StudyPlanner.variants(for: q, in: data).filter { !StudyPlanner.isListening($0) }
    for (i, item) in bad.prefix(2).enumerated() {
      _ = StudyPlanner.record(
        .init(root: q, question: item, fresh: true), response: item.answer, hinted: false,
        guessed: false, manualCorrect: nil, onPaper: false, into: &data, now: day(i == 0 ? 1 : 8))
    }
    XCTAssertFalse(
      StudyPlanner.status(for: q, in: data, now: day(9)).mastered,
      "未听音，完成 \(data.attempts.count) 道纯阅读后被标记听力已掌握")
    XCTAssertTrue(bad.isEmpty, "收到 \(bad.count) 道阅读题")
  }

  func testL02CorrectCaseOfProperNameInOriginalAndPractice() throws {
    var (data, q) = fixture()
    q.options = []
    q.kind = "语法填空"
    q.skill = "专名大小写"
    q.prompt = "Write the name of the country, with the correct capital letter: ___ (china)."
    q.answer = "China"
    q.studentAnswer = "china"
    data.questions = [q]
    XCTAssertTrue(q.isMistake, "明确考查首字母大写，错误原答 china 被当作正确")
    q.manualWrong = true
    data.questions = [q]
    let a = try XCTUnwrap(
      StudyPlanner.record(
        .init(root: q, question: q, fresh: false), response: "china", hinted: false, guessed: false,
        manualCorrect: nil, onPaper: false, into: &data, now: day(1)))
    XCTAssertFalse(a.correct, "练习 china 对 China 被判对")
    XCTAssertTrue(matchesStudyAnswer("b", "B"))
  }

  func testL03DelayedRetestKeepsLastUnseenAfterNewLapse() throws {
    var (data, q) = fixture()
    let items = StudyPlanner.variants(for: q, in: data)
    XCTAssertGreaterThanOrEqual(items.count, 3)
    func submit(_ question: StudyQuestion, _ d: Int, correct: Bool) throws {
      _ = try XCTUnwrap(
        StudyPlanner.record(
          .init(root: q, question: question, fresh: question.id != q.id),
          response: correct ? question.answer : "Z", hinted: false, guessed: false,
          manualCorrect: nil, onPaper: false, into: &data, now: day(d)))
    }
    // Leave exactly two unseen materials before the new lapse, even as the bank grows.
    for item in items.dropLast(2) { try submit(item, 1, correct: true) }
    try submit(q, 10, correct: false)
    try submit(items[items.count - 2], 11, correct: true)
    let reserved = try XCTUnwrap(items.last)
    let early = StudyPlanner.makePlan(data, now: day(12))
    XCTAssertFalse(early.contains(where: { $0.id == reserved.id }), "最近失误仅过两天，最后一份陌生材料已发放")
    let late = StudyPlanner.makePlan(data, now: day(18))
    XCTAssertTrue(late.contains(where: { $0.id == reserved.id }))
  }

  func testL04ChangedAudioInvalidatesOpenSession() {
    var (data, q) = fixture()
    q.kind = "听力"
    q.audioFile = "recording-A.mp3"
    data.questions = [q]
    let before = PlannedExercise(root: q, question: q, fresh: false)
    data.questions[0].audioFile = "recording-B.mp3"
    XCTAssertFalse(StudyPlanner.available(before, in: data), "更换录音后旧会话仍可提交")
  }

  func testL05CannotAttributeUnrelatedChildrenToOriginalSkill() {
    var (data, q) = fixture()
    var child = q
    child.id = UUID()
    child.examID = nil
    child.parentID = q.id
    child.skill = "时态"
    child.kind = "语法填空"
    child.passage = ""
    child.prompt = "She ___ (arrive) yesterday."
    child.answer = "arrived"
    child.options = []
    child.studentAnswer = ""
    data.questions.append(child)
    XCTAssertFalse(
      StudyPlanner.variants(for: q, in: data).contains { $0.id == child.id },
      "原关联仍将时态题发给范围限定专项")
  }

  @MainActor func testL06ChangingLegacyWritingRubricPreservesManualGrade() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let store = try StudyStore(root: path)
    var (data, q) = fixture()
    q.kind = "作文"
    q.options = []
    q.answer = "评分依据一"
    q.manualWrong = true
    data.questions = [q]
    let a = try XCTUnwrap(
      StudyPlanner.record(
        .init(root: q, question: q, fresh: false), response: "Dear Jane, thank you for the map.",
        hinted: false, guessed: false, manualCorrect: true, onPaper: false, into: &data, now: day(1)
      ))
    try store.commit(data)
    XCTAssertTrue(store.update { $0.questions[0].answer = "评分依据二" })
    XCTAssertEqual(
      store.data.attempts.first(where: { $0.id == a.id })?.correct, true, "更改评分依据后人工判对被改成判错")
  }

  @MainActor func testL07PrintedSheetDoesNotAcceptChangedOptionsAndAnswer() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let store = try StudyStore(root: path)
    var (data, q) = fixture()
    let sheet = PracticeSheet(
      created: day(1), entries: [PaperEntry(parentID: q.id, questionID: q.id)])
    let pdf = try XCTUnwrap(
      PracticePrinting.document(items: [.init(root: q, question: q, fresh: false)], sheet: sheet))
    XCTAssertTrue(pdf.string?.contains("A. A cat") == true)
    data.paperSheets = [sheet]
    try store.commit(data)
    XCTAssertTrue(
      store.update {
        $0.questions[0].options = ["A whale", "A cat"]
        $0.questions[0].answer = "B"
        $0.questions[0].studentAnswer = "A"
      })
    let remaining = sheet.remaining(in: store.learningData)
    XCTAssertTrue(
      remaining.isEmpty, "旧纸卷题A为 A cat，回录展示/判分却取 \(remaining.first?.question.options.first ?? "")")
  }

  @MainActor func testL08RevisionCannotRewritePastSelectedEnglishOption() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let store = try StudyStore(root: path)
    var (data, q) = fixture()
    let attempt = try XCTUnwrap(
      StudyPlanner.record(
        .init(root: q, question: q, fresh: false), response: "B", hinted: false, guessed: true,
        manualCorrect: nil, onPaper: false, into: &data, now: day(1)))
    try store.commit(data)
    XCTAssertTrue(store.update { $0.questions[0].options = ["A cat", "A whale"] })
    let entry = try XCTUnwrap(PracticeCorrection.entry(attempt.id, in: store.learningData))
    XCTAssertEqual(entry.displayedResponse, "B. A bird", "原先点选的 A bird 被替换为另一选项文字")
  }
  func testL09FullwidthSeparatorInChineseReference() {
    XCTAssertTrue(matchesStudyAnswer("traveled", "travelled｜traveled"))
    XCTAssertFalse(matchesStudyAnswer("travel", "travelled｜traveled"))
  }

  @MainActor func testLegacyMachineEvidenceChangesWithoutOverwritingOriginalOrTeachersGrade() throws
  {
    var (d, q) = fixture()
    q.options = []
    q.kind = "语法填空"
    q.prompt = "The country is ___."
    q.answer = "China"
    var written = q
    written.id = UUID()
    written.number = "22"
    written.kind = "应用文写作"
    written.manualWrong = true
    var changed = q
    changed.id = UUID()
    changed.number = "23"
    changed.correctedAt = day(6)
    d.questions = [q, written, changed]
    d.attempts = [q, written, changed].map { item in
      var a = Attempt(questionID: item.id, parentID: item.id, date: day(2))
      a.response = "china"
      a.correct = true
      return a
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try StudyStore(root: folder)
    try store.commit(d)
    let reload = try StudyStore(root: folder)
    XCTAssertEqual(reload.data.attempts.map(\.correct), [true, true, true])
    XCTAssertEqual(reload.learningData.attempts.map(\.correct), [false, true, true])
  }
  func testHearingInferenceLessonRequiresAnotherRecording() throws {
    var (d, q) = fixture()
    q.kind = "听力"
    q.skill = "听力推断"
    d.questions = [q]
    let lesson = try XCTUnwrap(WeaknessAnalysis.profile(d).first?.lesson)
    XCTAssertTrue(lesson.steps.joined().contains("重听"))
    XCTAssertTrue(lesson.transferCheck.contains("音频"))
  }
  func testPaperSignatureRejectsUntrackedChangeAndSupportsIntactLegacySheet() throws {
    var (data, q) = fixture()
    let unsigned = PracticeSheet(
      created: day(1), entries: [PaperEntry(parentID: q.id, questionID: q.id)])
    var signed = unsigned
    signed.entries[0].issuedSignature = PaperEntry.signature(of: q, root: q)
    XCTAssertEqual(signed.remaining(in: data, now: day(2)).count, 1)
    XCTAssertEqual(unsigned.remaining(in: data, now: day(2)).count, 1)
    data.questions[0].options.reverse()
    XCTAssertTrue(signed.remaining(in: data, now: day(2)).isEmpty)
  }

  func testOldPaperRequiresPerQuestionComparisonWhileSignedPaperSubmitsDirectly() throws {
    var (data, first) = fixture()
    var second = first
    second.id = UUID()
    second.number = "22"
    data.questions.append(second)
    let unsigned = PracticeSheet(created:day(1),entries:[first,second].map {
      PaperEntry(parentID:$0.id,questionID:$0.id)
    })
    let questions = unsigned.remaining(in:data, now:day(2))
    XCTAssertEqual(questions.count,2)
    guard questions.count == 2 else { return }
    func submit(_ item: PlannedExercise, confirmed: UUID?) -> Attempt? {
      StudyPlanner.record(item,response:"A",hinted:false,guessed:false,manualCorrect:nil,
                          onPaper:true,into:&data,now:day(2),confirmedPaperQuestion:confirmed)
    }
    XCTAssertNil(submit(questions[0],confirmed:nil))
    XCTAssertTrue(data.attempts.isEmpty)
    XCTAssertNotNil(submit(questions[0],confirmed:first.id))
    XCTAssertNil(submit(questions[1],confirmed:first.id))
    XCTAssertEqual(data.attempts.count,1)
    var signed = unsigned
    signed.entries[1].issuedSignature=PaperEntry.signature(of:second,root:second)
    let current = try XCTUnwrap(signed.remaining(in:data,now:day(2)).first)
    XCTAssertEqual(current.id,second.id)
    XCTAssertNotNil(submit(current,confirmed:nil))
  }
}
