import AppKit
import PDFKit
import SwiftUI
import Vision
import XCTest

@testable import EnglishStudy

final class OriginalPagePreviewTests: XCTestCase {
  @MainActor func testMissingPDFShowsRecoveryActionInOriginalPagePreview() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    let words = try await preview(url, index: 0)
    XCTAssertTrue(words.contains("原页") && words.contains("备份"), "缺失附件需显示原因和恢复方式，实际内容：" + words)
  }

  @MainActor func testInvalidPDFPageCannotDisplayAnotherPagesScore() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let png = directory.appendingPathComponent("score.png")
    try SampleBook.draw(["FIRST PAGE SCORE", "90/150"], to: png)
    let doc = PDFDocument()
    doc.insert(try XCTUnwrap(PDFPage(image: XCTUnwrap(NSImage(contentsOf: png)))), at: 0)
    let url = directory.appendingPathComponent("report.pdf")
    XCTAssertTrue(doc.write(to: url))
    let words = try await preview(url, index: 2)
    XCTAssertTrue(words.contains("页码"), "旧关联指到不存在的页时需要展示页码问题，实际内容：" + words)
    XCTAssertFalse(words.contains("FIRST"))
    let valid = try await preview(url, index: 0)
    XCTAssertTrue(valid.contains("FIRST"), "仍应能打开实际存在的页：" + valid)
  }

  @MainActor private func preview(_ url: URL, index: Int) async throws -> String {
    _ = NSApplication.shared
    let page = PageAsset(examID: UUID(), role: "答题卡", file: url.lastPathComponent, name: "卷面.pdf", index: index)
    let view = NSHostingView(rootView: LearningPageView(url: url, page: page).frame(width: 720, height: 650))
    let window = NSWindow(contentRect: NSRect(x: -12800, y: -12800, width: 720, height: 650),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    window.orderBack(nil)
    window.setFrameOrigin(NSPoint(x: -12800, y: -12800))
    defer { window.orderOut(nil) }
    try await Task.sleep(nanoseconds: 300_000_000)
    view.layoutSubtreeIfNeeded()
    let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let req = VNRecognizeTextRequest()
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    req.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: XCTUnwrap(rep.cgImage)).perform([req])
    return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
  }
}
