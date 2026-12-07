import AppKit
import SwiftUI
import Vision
import XCTest

@testable import EnglishStudy

final class PaperReviewTests: XCTestCase {
  private func exam(_ sections: [ScoreLine]) -> Exam {
    var e = Exam(name: "月考")
    e.score = ExamScore(absent: false, earned: 90, maximum: 150, lines: sections, source: "教师批卷")
    return e
  }

  private func original(in e: Exam, kind: ScoreCategory, number: String) -> StudyQuestion {
    var q = StudyQuestion(examID: e.id, number: number)
    q.kind = kind.rawValue
    q.answer = "C"
    q.studentAnswer = "A"
    q.confirmed = true
    return q
  }

  func testRanksAbsolutePointsOnSelectedPaperAndIgnoresOthers() throws {
    // Listening loses every mark, but this paper's larger reading section loses more points.
    let selected = exam([.init(category: .listening, earned: 0, maximum: 10),
      .init(category: .allReading, earned: 30, maximum: 50)])
    let elsewhere = exam([])
    let outside = original(in: elsewhere, kind: .reading, number: "21")
    var pending = original(in: selected, kind: .reading, number: "22")
    pending.confirmed = false
    let valid = original(in: selected, kind: .gap, number: "36")
    let data = StudyData(questions: [outside, pending, valid])
    guard case let .section(line, tied, question) = PaperReview.firstStep(for: selected, in: data)
    else { return XCTFail("应找到本卷有分值依据的板块") }
    XCTAssertEqual(line.category, .allReading)
    XCTAssertEqual(line.lost, 20)
    XCTAssertEqual(tied, [.allReading])
    XCTAssertEqual(question?.id, valid.id)
    XCTAssertTrue(line.category.reviewAction(for: valid).contains("空格"))
  }

  func testTiedZeroAndFractionalMarksPreferVerifiedExample() {
    let half = Decimal(string: "7.5")!
    let e = exam([.init(category: .practical, earned: half, maximum: 15),
                  .init(category: .grammar, earned: 0, maximum: half)])
    let q = original(in: e, kind: .grammar, number: "57")
    guard case let .section(line, tied, first) = PaperReview.firstStep(for: e, in: StudyData(questions: [q]))
    else { return XCTFail("应从并列的分项中选出一项") }
    XCTAssertEqual(line.earned, 0)
    XCTAssertEqual(line.maximum, half)
    XCTAssertEqual(tied, [.practical, .grammar])
    XCTAssertEqual(first?.id, q.id)
    XCTAssertEqual(line.category, .grammar)
  }

  func testIncompleteMarksAbsenceAndMissingQuestionsStayDistinct() {
    let data = StudyData()
    var e = exam([])
    guard case .needsSections = PaperReview.firstStep(for: e, in: data) else { return XCTFail("只有总分") }
    e.score?.lines = [.init(category: .reading, earned: 10, maximum: 10)]
    guard case .noKnownLoss = PaperReview.firstStep(for: e, in: data) else { return XCTFail("仅已录项满分") }
    e.score?.lines = [.init(category: .other, earned: 1, maximum: 10)]
    guard case let .section(line, _, first) = PaperReview.firstStep(for: e, in: data) else { return XCTFail("已批分项无原题") }
    XCTAssertEqual(line.lost, 9)
    XCTAssertNil(first)
    e.score?.absent = true
    guard case .absent = PaperReview.firstStep(for: e, in: data) else { return XCTFail("缺考卷") }
    e.score = nil
    guard case .needsSections = PaperReview.firstStep(for: e, in: data) else { return XCTFail("未录卷") }
  }

  @MainActor func testReviewButtonsOpenThisQuestionAndThisExam() async throws {
    _ = NSApplication.shared
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try StudyStore(root: folder)
    try SampleBook.prepareProfile(store)
    let e = try XCTUnwrap(store.data.exams.first)
    let q = try XCTUnwrap(store.learningData.questions.first { $0.examID == e.id && $0.isMistake })
    func setSection(_ type: ScoreCategory) {
      let mark = exam([ScoreLine(category: type, earned: 5, maximum: 15)]).score
      XCTAssertTrue(store.update { $0.exams[0].score = mark })
    }
    setSection(.reading)
    var openedExam: UUID?
    var openedQuestion: UUID?
    let size = NSSize(width: 840, height: 760)
    let view = NSHostingView(rootView: ScrollView {
      ScoreReport(openPractice: { openedQuestion = $0 }, openExam: { openedExam = $0 })
    }.padding().environmentObject(store).frame(width: size.width, height: size.height).studyTheme())
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.contentView = view
    window.setFrameOrigin(NSPoint(x: -12800, y: -12800))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    func click(_ text: String) async throws {
      try await Task.sleep(nanoseconds: 160_000_000)
      view.layoutSubtreeIfNeeded()
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let request = VNRecognizeTextRequest()
      request.recognitionLanguages = ["zh-Hans", "en-US"]
      request.usesLanguageCorrection = false
      try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
      let rect = try XCTUnwrap(request.results?.first {
        $0.topCandidates(1).first?.string.replacingOccurrences(of: " ", with: "").contains(text) == true
      }?.boundingBox, "没有找到按钮 " + text)
      let location = NSPoint(x: rect.midX * size.width, y: rect.midY * size.height)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location,
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
      }
    }
    try await click("查看同考点练习")
    XCTAssertEqual(openedQuestion, q.id)
    setSection(.listening)
    try await click("打开本卷核对")
    XCTAssertEqual(openedExam, e.id)
    setSection(.reading)
    try await click("复盘第21题")
    try await Task.sleep(nanoseconds: 200_000_000)
    XCTAssertNotNil(window.attachedSheet)
  }
}
