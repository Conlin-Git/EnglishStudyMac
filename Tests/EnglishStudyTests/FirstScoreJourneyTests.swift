import AppKit
import SwiftUI
import Vision
import XCTest

@testable import EnglishStudy

final class FirstScoreJourneyTests: XCTestCase {
  @MainActor func testCancelInvalidAndSaveFromAnEmptyLibrary() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let host = AppHost(libraryRoot: directory)
    let store = try XCTUnwrap(host.store)
    let size = NSSize(width: 1120, height: 820)
    let view = NSHostingView(rootView: ShellView(host: host).environmentObject(store)
      .frame(width: size.width, height: size.height).studyTheme())
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.contentView = view
    window.setFrameOrigin(NSPoint(x: -12800, y: -12800))
    window.orderBack(nil)
    defer { window.orderOut(nil) }

    func inspect(_ win: NSWindow, named name: String? = nil) async throws -> [(String, NSPoint)] {
      try await Task.sleep(nanoseconds: 230_000_000)
      let canvas = try XCTUnwrap(win.contentView)
      canvas.layoutSubtreeIfNeeded()
      let rep = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
      canvas.cacheDisplay(in: canvas.bounds, to: rep)
      if let name, let path = ProcessInfo.processInfo.environment["STUDY_PREVIEW_FOLDER"] {
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(
          to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
      }
      let request = VNRecognizeTextRequest()
      request.recognitionLanguages = ["zh-Hans", "en-US"]
      request.usesLanguageCorrection = false
      try VNImageRequestHandler(cgImage: XCTUnwrap(rep.cgImage)).perform([request])
      return (request.results ?? []).map {
        let b = $0.boundingBox
        let point = NSPoint(x: b.midX * canvas.bounds.width,
                            y: (canvas.isFlipped ? 1 - b.midY : b.midY) * canvas.bounds.height)
        return ($0.topCandidates(1).first?.string.replacingOccurrences(of: " ", with: "") ?? "",
                canvas.convert(point, to: nil))
      }
    }
    func click(_ title: String, in win: NSWindow) async throws {
      let result = try await inspect(win)
      let location = try XCTUnwrap(result.first { $0.0.contains(title) }?.1,
        "未找到 " + title + "，当前文字 " + result.map(\.0).joined(separator: " / "))
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        win.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil,
          eventNumber: 0, clickCount: 1, pressure: 1)))
      }
    }
    func openForm() async throws -> NSWindow {
      try await click("先记一次成绩", in: window)
      try await Task.sleep(nanoseconds: 220_000_000)
      return try XCTUnwrap(window.attachedSheet)
    }
    func fill(_ fieldName: String, _ value: String, in sheet: NSWindow) throws {
      func fields(_ view: NSView) -> [NSTextField] {
        if let text = view as? NSTextField { return [text] }
        return view.subviews.flatMap(fields)
      }
      let all = fields(try XCTUnwrap(sheet.contentView))
      let field = try XCTUnwrap(all.first { ($0.placeholderString ?? "").hasPrefix(fieldName) },
        "未找到输入框 " + fieldName + "，实际 " + all.compactMap(\.placeholderString).joined(separator: " / "))
      XCTAssertTrue(sheet.makeFirstResponder(field))
      let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
      editor.selectAll(nil)
      editor.insertText(value, replacementRange: editor.selectedRange())
      sheet.makeFirstResponder(nil)
    }

    let canceled = try await openForm()
    try fill("考试名称", "临时草稿", in: canceled)
    try await click("取消", in: canceled)
    try await Task.sleep(nanoseconds: 230_000_000)
    XCTAssertNil(window.attachedSheet)
    XCTAssertTrue(store.data.exams.isEmpty)

    let sheet = try await openForm()
    try fill("考试名称", "十二月月考", in: sheet)
    try fill("卷面实得", "151", in: sheet)
    try fill("本卷满分", "150", in: sheet)
    try fill("成绩出处", "教师批改的答题卡", in: sheet)
    try await click("保存成绩", in: sheet)
    let rejected = try await inspect(sheet)
    XCTAssertTrue(rejected.contains { $0.0.contains("满分以内") })
    XCTAssertTrue(store.data.exams.isEmpty)
    XCTAssertTrue(window.attachedSheet === sheet)
    try fill("卷面实得", "90", in: sheet)
    try await click("保存成绩", in: sheet)
    let report = try await inspect(window, named: "first-score-report")
    XCTAssertNil(window.attachedSheet)
    XCTAssertTrue(report.contains { $0.0.contains("90/150") })
    XCTAssertTrue(report.contains { $0.0.contains("本卷先复盘") })
    XCTAssertEqual(store.data.exams.count, 1)
    let restarted = AppHost(libraryRoot: directory)
    let reopened = try XCTUnwrap(restarted.store?.data.exams.first)
    XCTAssertEqual(reopened.name, "十二月月考")
    XCTAssertEqual(reopened.score?.earned, 90)
    XCTAssertEqual(reopened.score?.maximum, 150)
    XCTAssertEqual(reopened.score?.source, "教师批改的答题卡")
    XCTAssertTrue(reopened.score?.lines.isEmpty == true)
  }
}
