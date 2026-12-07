import AppKit
import SwiftUI
import Vision
import XCTest

@testable import EnglishStudy

final class CorrectionGuideTests: XCTestCase {
  func testPracticeFormatsUseDistinctEvidenceAndActions() {
    func guide(_ kind: String) -> CorrectionGuide {
      CorrectionGuide.forQuestion(StudyQuestion(kind: kind))
    }
    let formats = ["听力", "阅读理解", "完形填空", "语法填空", "读后续写", "应用文写作", "七选五", "其他"]
    let guides = formats.map(guide)
    XCTAssertEqual(Set(guides.map(\.evidence)).count, formats.count)
    XCTAssertEqual(Set(guides.map(\.action)).count, formats.count)
    XCTAssertEqual(guide("篇章衔接"), guide("七选五"))
    XCTAssertEqual(guide("七选五单空巩固"), guide("七选五"))
    XCTAssertEqual(guide("语法选择"), guide("语法填空"))
    XCTAssertTrue(guide("完形填空").evidence.contains("语境") || guide("完形填空").evidence.contains("前后文"))
    XCTAssertTrue(guide("语法填空").evidence.contains("句子成分"))
  }

  @MainActor func testOpeningGuideShowsReadingPromptsAndKeepsNotesEmpty() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root)
    try SampleBook.prepareProfile(store)
    let exercise = try XCTUnwrap(StudyPlanner.makePlan(store.learningData).first {
      $0.question.kind == "阅读理解" && $0.question.id == $0.root.id
    })
    var attempt: Attempt?
    XCTAssertTrue(store.update { data in
      attempt = StudyPlanner.record(exercise, response: exercise.question.studentAnswer, hinted: false,
        guessed: false, manualCorrect: nil, onPaper: false, into: &data)
    })
    let recorded = try XCTUnwrap(attempt)
    let size = NSSize(width: 640, height: 660)
    let host = NSHostingView(rootView: PracticeCorrectionEditor(attemptID: recorded.id)
      .environmentObject(store).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.contentView = host
    window.setFrameOrigin(NSPoint(x: -12800, y: -12800))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    try await Task.sleep(nanoseconds: 180_000_000)
    host.layoutSubtreeIfNeeded()
    let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    if let folder = ProcessInfo.processInfo.environment["STUDY_PREVIEW_FOLDER"] {
      let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
      try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("guided-correction.png"))
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    try VNImageRequestHandler(cgImage: try XCTUnwrap(image.cgImage)).perform([request])
    let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
      .joined().replacingOccurrences(of: " ", with: "")
    XCTAssertTrue(words.contains("人群"), words)
    XCTAssertTrue(words.contains("卷上做的动作"), words)
    XCTAssertEqual(store.data.attempts.first(where: { $0.id == recorded.id }), recorded)
    XCTAssertNil(recorded.reflection)
  }
}
