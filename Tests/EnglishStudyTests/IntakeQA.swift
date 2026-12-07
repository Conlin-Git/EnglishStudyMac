import AppKit
import XCTest

@testable import EnglishStudy

final class IntakeQA: XCTestCase {
  private func exam(_ numbers: [String] = ["21"]) -> Exam {
    Exam(name: "QA 模拟批改卷", expectedNumbers: numbers)
  }
  private func page(_ e: Exam, _ role: String, _ text: String) -> PageAsset {
    PageAsset(examID: e.id, role: role, name: role, text: text, state: "已校对文字")
  }
  private func root(_ e: Exam) -> StudyQuestion {
    StudyQuestion(
      examID: e.id, number: "21", prompt: "Who received a map?",
      options: ["Hikers", "Guests"], studentAnswer: "A", answer: "B", skill: "细节定位", confirmed: true
    )
  }
  func testI01SeparatedDoubleMarkMustNotBecomeSingleAnswer() throws {
    let e = exam()
    let paper = page(e, "试卷", "21. Which group?\nA. Hikers\nB. Guests\nC. Runners\nD. Students")
    let card = page(e, "答题卡", "21. A、C\n22. B")
    let key = page(e, "参考答案", "21. A")
    let draft = try XCTUnwrap(
      IntakeDrafts.collect(exam: e, pages: [paper, card, key], existing: []).first)
    XCTAssertEqual(IntakeReader.answerPairs("21. B，22. C"), ["21": "B", "22": "C"])
    XCTAssertNil(IntakeReader.answerPairs("21. B/C")["21"])
    XCTAssertTrue(
      draft.studentAnswer.isEmpty,
      "Detected answer: \(draft.studentAnswer), parsed: \(IntakeReader.evidence(on:card))")
  }
  @MainActor func testI02EditingSourceReopensLinkedQuestion() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let st = try StudyStore(root: folder)
    let e = exam()
    let paper = page(e, "试卷", "21. Who received a map?\nA. Hikers\nB. Guests")
    var q = root(e)
    q.pageIDs = [paper.id]
    try st.commit(StudyData(exams: [e], pages: [paper], questions: [q]))
    XCTAssertEqual(st.coverageCounts.verified, 1)
    XCTAssertTrue(
      st.update { $0.pages[0].text = "21. Who did not receive a map?\nA. Hikers\nB. Guests" })
    let state = try XCTUnwrap(ExamCoverage.report(exam: e, in: st.data).rows.first)
    XCTAssertFalse(
      state.state == .verified && StudyPlanner.makePlan(st.learningData).contains { $0.id == q.id },
      "state=\(state.state.rawValue); still practices \(q.prompt)")
    XCTAssertEqual(state.state, .pending)
    XCTAssertTrue(
      st.update {
        $0.questions[0].prompt = "Who did not receive a map?"
        $0.questions[0].confirmed = true
      })
    let reopened = try StudyStore(root: folder)
    XCTAssertEqual(reopened.coverageCounts.verified, 1)
    XCTAssertEqual(
      StudyPlanner.makePlan(reopened.learningData).first?.question.prompt,
      "Who did not receive a map?")
  }
  func testI03PassageDependentReadingMustNotStartWithoutMaterial() throws {
    let e = exam()
    let paper = page(
      e, "试卷",
      "Guests received maps. Hikers received pens.\n21. According to the passage, who received a map?\nA. Hikers\nB. Guests"
    )
    let card = page(e, "答题卡", "21. A")
    let key = page(e, "参考答案", "21. B")
    var q = try XCTUnwrap(
      IntakeDrafts.collect(exam: e, pages: [paper, card, key], existing: []).first)
    let warning = ExamCoverage.invalidAssessment(q)
    q.confirmed = true
    let data = StudyData(exams: [e], pages: [paper, card, key], questions: [q])
    let offered = StudyPlanner.makePlan(data).contains { $0.id == q.id }
    XCTAssertTrue(
      !q.passage.isEmpty || warning != nil || !offered,
      "draft passage=<\(q.passage)>, validation=\(String(describing:warning)), offered=\(offered)")
  }
  func testI04SupportedNumberManifestMatchesPrintedSubparts() throws {
    let e = exam(try ExamCoverage.expectedNumbers("56(1)，56(2)"))
    let paper = page(e, "试卷", "56(1). Fill in the first verb.\n56(2). Fill in the second verb.")
    let draft = IntakeDrafts.collect(exam: e, pages: [paper], existing: [])
    XCTAssertEqual(draft.map(\.number), e.expectedNumbers!)
    XCTAssertEqual(IntakeReader.answerPairs("56(1). B\n56(2). C"), ["56(1)": "B", "56(2)": "C"])
  }
  @MainActor func testI05AbsenceDoesNotAskForNonexistentStudentAnswers() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let st = try StudyStore(root: folder)
    var e = exam(["21", "22"])
    e.score = ExamScore(absent: true, lines: [], source: "老师考勤记录")
    try st.commit(StudyData(exams: [e]))
    XCTAssertEqual(
      st.coverageCounts.missing, 0,
      "Absent exam generates \(st.coverageCounts.missing) missing rows and \(st.coverageCounts.attention) to-dos"
    )
    guard case .absentOnly = StudentStart.assess(st.learningData, coverage: st.coverageCounts)
    else {
      return XCTFail("缺考题库首页应能引导学生导入实际参加的试卷")
    }
  }
  func testI06FullwidthAcceptedAlternativeGradesCorrectly() {
    let e = exam()
    var q = StudyQuestion(
      examID: e.id, number: "56", kind: "语法填空", prompt: "She ____ here since May.",
      studentAnswer: "has lived", answer: "has lived｜has been living", confirmed: true)
    q.options = []
    XCTAssertTrue(
      ExamCoverage.invalidAssessment(q) != nil || !q.isMistake,
      "confirmed=\(q.confirmed), gradeWrong=\(q.isMistake)")
  }
  @MainActor func testI07SameJPEGRenamedDoesNotProduceDuplicatePaperEvidence() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let png = dir.appendingPathComponent("source.png")
    try SampleBook.draw(["21. Who received a free map?", "A. Members", "B. Guests"], to: png)
    let jpeg = try XCTUnwrap(
      NSBitmapImageRep(data: Data(contentsOf: png))?.representation(using: .jpeg, properties: [:]))
    let a = dir.appendingPathComponent("camera.jpg")
    let b = dir.appendingPathComponent("老师转发.jpeg")
    try jpeg.write(to: a)
    try jpeg.write(to: b)
    XCTAssertEqual(try IntakeReader.count(a), 1)
    XCTAssertEqual(try IntakeReader.count(b), 1)
    let st = try StudyStore(root: dir.appendingPathComponent("db"))
    let e = exam()
    var p = page(e, "试卷", "21. Who received a free map?")
    p.file = try st.importFile(a)
    let secondKey = try st.importFile(b)
    var oldJPEG = p
    oldJPEG.file = secondKey
    XCTAssertTrue(
      IntakeReader.alreadyImported(p.file, index: 0, examID: e.id, role: "试卷", pages: [oldJPEG]))
    XCTAssertTrue(FileManager.default.fileExists(atPath: st.fileURL(oldJPEG.file).path))
    XCTAssertFalse(
      IntakeReader.alreadyImported(p.file, index: 0, examID: UUID(), role: "试卷", pages: [oldJPEG]))
    var pages = [p]
    if !IntakeReader.alreadyImported(secondKey, index: 0, examID: e.id, role: "试卷", pages: pages) {
      var p2 = page(e, "试卷", p.text)
      p2.file = secondKey
      pages.append(p2)
    }
    XCTAssertFalse(
      IntakeReader.alreadyImported(secondKey, index: 1, examID: e.id, role: "试卷", pages: pages))
    XCTAssertFalse(
      IntakeReader.alreadyImported(secondKey, index: 0, examID: e.id, role: "参考答案", pages: pages))
    let report = ExamCoverage.report(exam: e, in: StudyData(exams: [e], pages: pages))
    XCTAssertEqual(
      pages.count, 1, "\(pages.count) copies, coverage conflicts=\(report.counts.conflict)")
  }
  @MainActor func testI08RealOCRInlineGrammarNumbers() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let png = folder.appendingPathComponent("reading.png")
    try SampleBook.draw(
      [
        "Complete the passage.", "He 56 ______ (live) here since May.",
        "Yesterday, he 57 ______ (buy) a bicycle.",
      ], to: png)
    let read = try IntakeReader.recognition(png, index: 0, mode: .page)
    XCTAssertTrue(read.text.contains("56") && read.text.contains("57"), read.text)
    let candidates = IntakeReader.candidates(read.text)
    XCTAssertEqual(candidates.map(\.number), ["56", "57"], "real OCR: \(read.text)")
    XCTAssertTrue(candidates.allSatisfy { $0.kind == "语法填空" && $0.passage.contains("____") })
    XCTAssertTrue(IntakeReader.candidates("They met in 2020 (May).").isEmpty)
  }
  func testI09ResolveConflictMustExpireAfterRecordTextChanges() throws {
    var e = exam()
    var q = root(e)
    let card = page(e, "答题卡", "21. B")
    var data = StudyData(exams: [e], pages: [card], questions: [q])
    let row = try XCTUnwrap(ExamCoverage.report(exam: e, in: data).rows.first)
    XCTAssertTrue(row.canResolveConflict)
    e.coverageDecisions = ["21": row.fingerprint]
    data.exams = [e]
    XCTAssertEqual(ExamCoverage.report(exam: e, in: data).rows.first?.state, .verified)
    q.prompt = "Which group DID NOT receive a map?"
    q.options = ["Guests", "Hikers"]
    data.questions = [q]
    XCTAssertEqual(
      ExamCoverage.report(exam: e, in: data).rows.first?.state, .conflict,
      "old decision remains active after stem/option meanings were reversed")
  }
  func testI10ListeningInferenceIsNotTaggedAsReading() throws {
    var q = root(exam())
    q.kind = "听力"
    q.prompt = "What can we infer from the conversation?"
    let proposal = try XCTUnwrap(IntakeDiagnosis.suggest(for: q))
    XCTAssertFalse(
      proposal.skill.contains("阅读"),
      "suggested=\(proposal.skill), prompt to student=\(proposal.check)")
  }
}
