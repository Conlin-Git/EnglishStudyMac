import AppKit
import XCTest

@testable import EnglishStudy

final class CoverageTests: XCTestCase {
  func testDiscontinuousNumbersAndSubjectiveLabels() throws {
    XCTAssertEqual(
      try ExamCoverage.expectedNumbers("１–３，3， 5 8-9，56(1)、应用文；读后续写"),
      ["1", "2", "3", "5", "8", "9", "56(1)", "应用文", "读后续写"])
    XCTAssertThrowsError(try ExamCoverage.expectedNumbers("4-2"))
    XCTAssertThrowsError(try ExamCoverage.expectedNumbers("12-"))
    XCTAssertEqual(
      IntakeReader.candidates("第０２题：What happened?\nA. She left.\nB. She stayed.").first?.number,
      "2")
  }

  func testStrictAnswerParsingAndUncertainGroups() {
    XCTAssertEqual(
      IntakeReader.answerPairs("21. A short walk to school.\n22. B\n23. AC\n24.？"), ["22": "B"])
    XCTAssertEqual(
      IntakeReader.answerPairs("1-5 A B C D A\n6. B 7. C"),
      ["1": "A", "2": "B", "3": "C", "4": "D", "5": "A", "6": "B", "7": "C"])
    XCTAssertEqual(IntakeReader.answerEvidence("1-4 ABC")["2"], ["?"])
    XCTAssertNil(IntakeReader.answerPairs("21. A\n21. B")["21"])
  }

  func testAmbiguityOnOnePageCannotBeMaskedByAnotherPage() throws {
    let e = Exam(name: "样卷", expectedNumbers: ["21"])
    let paper = PageAsset(examID: e.id, text: "21. Which detail is true?")
    let blurry = PageAsset(examID: e.id, role: "答题卡", text: "21. A\n21. ?")
    let card = PageAsset(examID: e.id, role: "答题卡", text: "21. B")
    let key = PageAsset(examID: e.id, role: "参考答案", text: "21. C")
    let pages = [paper, blurry, card, key]
    let q = try XCTUnwrap(IntakeDrafts.collect(exam: e, pages: pages, existing: []).first)
    XCTAssertEqual(q.studentAnswer, "")
    XCTAssertEqual(q.answer, "C")
    let report = ExamCoverage.report(
      exam: e, in: StudyData(exams: [e], pages: pages, questions: [q]))
    XCTAssertEqual(report.rows.first?.state, .conflict)
    XCTAssertEqual(Set(report.rows.first?.pageIDs ?? []), Set(pages.map(\.id)))
  }

  func testMissingDraftMissingKeyAndUnreadablePagesVisible() throws {
    var e = Exam(name: "样卷", expectedNumbers: ["21", "23", "56(1)", "应用文"])
    let page = PageAsset(examID: e.id, text: "21. What happened?\n23. Where is it?")
    let unknown = PageAsset(
      examID: e.id, text: "This page has no identifiable question number.", state: "已识别")
    let q = StudyQuestion(
      examID: e.id, number: "21", prompt: "What happened?", studentAnswer: "A", answer: "C",
      confirmed: true)
    let draft = StudyQuestion(examID: e.id, number: "23", prompt: "Where is it?")
    let manual = StudyQuestion(
      examID: e.id, number: "应用文", kind: "应用文写作", prompt: "写作", manualWrong: true)
    let d = StudyData(exams: [e], pages: [page, unknown], questions: [q, draft, manual])
    let c = ExamCoverage.report(exam: e, in: d).counts
    XCTAssertEqual(c.expected, 4)
    XCTAssertEqual(c.confirmedMistakes, 1)
    XCTAssertEqual(c.missing, 1)
    XCTAssertEqual(c.markedMissingKey, 1)
    XCTAssertEqual(c.pending, 1)
    XCTAssertEqual(c.verified, 1)
    XCTAssertEqual(c.unresolvedPages, 1)
    XCTAssertEqual(c.attention, 4)
    e.checkedMaterialPageIDs = [unknown.id]
    XCTAssertEqual(ExamCoverage.report(exam: e, in: d).counts.unresolvedPages, 0)
  }

  func testConflictResolutionExpiresWhenSourceChanges() throws {
    var e = Exam(name: "样卷", expectedNumbers: ["2"])
    let p = PageAsset(examID: e.id, text: "2. What happened?")
    let card = PageAsset(examID: e.id, role: "答题卡", text: "2. A")
    let other = PageAsset(examID: e.id, role: "答题卡", text: "2. B")
    let q = StudyQuestion(
      examID: e.id, number: "2", prompt: "What happened?", studentAnswer: "B", answer: "C",
      confirmed: true)
    var data = StudyData(exams: [e], pages: [p, card, other], questions: [q])
    let row = try XCTUnwrap(ExamCoverage.report(exam: e, in: data).rows.first)
    XCTAssertEqual(row.state, .conflict)
    XCTAssertTrue(row.canResolveConflict)
    e.coverageDecisions = ["2": row.fingerprint]
    XCTAssertEqual(ExamCoverage.report(exam: e, in: data).rows.first?.state, .verified)
    data.pages[1].text = "2. D"
    XCTAssertEqual(ExamCoverage.report(exam: e, in: data).rows.first?.state, .conflict)
  }

  func testExtraNumbersCountAndLegacyExpectationsRemainUnknown() throws {
    let e = Exam(name: "样卷", expectedNumbers: ["4"])
    let demo = Exam(name: "示例", isDemo: true, expectedNumbers: ["1"])
    let extra = PageAsset(examID: e.id, text: "25. Unexpected printed number")
    let older = Exam(name: "旧卷")
    let d = StudyData(exams: [e, demo, older], pages: [extra])
    let summary = ExamCoverage.summary(in: d)
    XCTAssertEqual(summary.expected, 1)
    XCTAssertEqual(summary.unconfiguredExams, 1)
    XCTAssertEqual(summary.missing, 1)
    XCTAssertEqual(summary.conflict, 1)
    XCTAssertEqual(ExamCoverage.summary(in: d, includeDemo: true).expected, 2)
    let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(older)) as! [String: Any]
    let json = try JSONSerialization.data(
      withJSONObject: raw.filter {
        !["coverageDecisions", "expectedNumbers", "checkedMaterialPageIDs"].contains($0.key)
      })
    let loaded = try JSONDecoder().decode(Exam.self, from: json)
    XCTAssertNil(loaded.expectedNumbers)
  }

  func testLegacyVerifiedFlagRequiresACompleteAssessment() {
    let e = Exam(name: "复核", expectedNumbers: ["1", "2", "3", "4", "5", "6", "7"])
    let baseline = StudyQuestion(
      examID: e.id, number: "1", prompt: "Which detail is true?", options: ["yes", "no"],
      studentAnswer: "A", answer: "B", confirmed: true)
    var rows: [StudyQuestion] = []
    for n in 1...7 {
      var q = baseline
      q.id = UUID()
      q.number = String(n)
      switch n {
      case 1: q.studentAnswer = ""
      case 2:
        q.kind = "读后续写"
        q.options = []
        q.answer = "参考评分"
        q.studentAnswer = "My story."
      case 3: q.prompt = ""
      case 4: q.answer = "D"
      case 5: q.studentAnswer = "C"
      case 6:
        q.studentAnswer = ""
        q.manualWrong = true
      default: break
      }
      rows.append(q)
    }
    let report = ExamCoverage.report(exam: e, in: StudyData(exams: [e], questions: rows))
    XCTAssertEqual(report.counts.pending, 5)
    XCTAssertEqual(report.counts.verified, 2)
    XCTAssertEqual(report.counts.confirmedMistakes, 2)
  }

  func testReplacedPageReopensManualResolution() throws {
    var e = Exam(name: "替换页", expectedNumbers: ["21"])
    var blank = PageAsset(examID: e.id, file: "old.png", text: "没有题号", state: "已识别")
    let paper = PageAsset(examID: e.id, file: "other.png", text: "21. What happened?")
    var card = PageAsset(examID: e.id, role: "答题卡", file: "card.png", text: "21. C")
    let q = StudyQuestion(
      examID: e.id, number: "21", prompt: "What happened?", studentAnswer: "B", answer: "D",
      confirmed: true)
    e.checkedMaterialPageIDs = [blank.id]
    var before = StudyData(exams: [e], pages: [blank, paper, card], questions: [q])
    let fingerprint = try XCTUnwrap(
      ExamCoverage.report(exam: e, in: before).rows.first?.fingerprint)
    e.coverageDecisions = ["21": fingerprint]
    before.exams = [e]
    XCTAssertEqual(ExamCoverage.report(exam: e, in: before).rows.first?.state, .verified)
    XCTAssertEqual(ExamCoverage.report(exam: e, in: before).counts.unresolvedPages, 0)
    var next = before
    blank.file = "new.png"
    card.index = 1
    next.pages = [blank, paper, card]
    ExamCoverage.invalidateChangedPages(before: before, after: &next)
    XCTAssertEqual(ExamCoverage.report(exam: next.exams[0], in: next).counts.unresolvedPages, 1)
    XCTAssertEqual(ExamCoverage.report(exam: next.exams[0], in: next).rows.first?.state, .conflict)
    var edited = before
    edited.pages[0].text = "new OCR without question numbers"
    ExamCoverage.invalidateChangedPages(before: before, after: &edited)
    XCTAssertEqual(ExamCoverage.report(exam: edited.exams[0], in: edited).counts.unresolvedPages, 1)
  }

  func testLowConfidenceAnswersAreHeldAndCanBeClearedByReview() {
    let e = Exam(name: "样卷", expectedNumbers: ["21"])
    let paper = PageAsset(examID: e.id, text: "21. Who came?")
    var card = PageAsset(examID: e.id, role: "答题卡", text: "21. B", state: "待校对 · 1 行低置信文字")
    var data = StudyData(exams: [e], pages: [paper, card])
    XCTAssertEqual(ExamCoverage.report(exam: e, in: data).counts.unresolvedPages, 1)
    XCTAssertEqual(
      IntakeDrafts.collect(exam: e, pages: data.pages, existing: []).first?.studentAnswer, "")
    card.state = "已校对文字"
    data.pages = [paper, card]
    XCTAssertEqual(
      IntakeDrafts.collect(exam: e, pages: data.pages, existing: []).first?.studentAnswer, "B")
  }

  @MainActor func testTwoColumnPhotoPreservesLeftThenRightOrder() throws {
    let bitmap = try XCTUnwrap(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1800, pixelsHigh: 800, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    NSColor.white.setFill()
    NSBezierPath(rect: CGRect(x: 0, y: 0, width: 1800, height: 800)).fill()
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 43), .foregroundColor: NSColor.black,
    ]
    for (i, text) in [
      "21. Who went to the library?", "22. Which book was useful?", "23. Who stayed at school?",
      "24. Who read the report?",
    ].enumerated() {
      (text as NSString).draw(
        at: CGPoint(x: i < 2 ? 40 : 930, y: i.isMultiple(of: 2) ? 620 : 360), withAttributes: attrs)
    }
    NSGraphicsContext.restoreGraphicsState()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    let recognized = try IntakeReader.recognition(url, index: 0, mode: .twoColumns)
    XCTAssertEqual(
      IntakeReader.candidates(recognized.text).map(\.number), ["21", "22", "23", "24"],
      recognized.text)
  }

  func testOMRHighContrastDoubleMarkAndBlankRemainUncertain() throws {
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 200,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
    ctx.setFillColor(gray: 0, alpha: 1)
    // First question has one dark mark plus another half-filled cell. The second is blank.
    ctx.fill(CGRect(x: 40, y: 140, width: 21, height: 21))
    ctx.fill(CGRect(x: 94, y: 140, width: 13, height: 21))
    let result = try IntakeReader.marks(
      XCTUnwrap(ctx.makeImage()), first: CGPoint(x: 0.25, y: 0.25), last: CGPoint(x: 0.75, y: 0.75),
      rows: 2, columns: 3, start: 21)
    XCTAssertEqual(result, "21. ?\n22. ?")
  }
}
