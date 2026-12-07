import AppKit
import SwiftUI
import Vision
import XCTest

@testable import EnglishStudy

final class ReaderJourneyTests: XCTestCase {
  @MainActor func testLargeTypeAnswerAndCorrection() async throws {
    try await journey(sidebar: false)
  }
  @MainActor func testSidebarClearsConditionalPracticeSelection() async throws {
    try await journey(sidebar: true)
  }
  @MainActor func testUncuedCheckShowsEvidenceOnlyAfterSubmission() async throws {
    try await journey(sidebar: false, uncued: true)
  }
  @MainActor func testListeningTranscriptAppearsOnlyAfterAudioAndSubmission() async throws {
    try await journey(sidebar: false, listening: true)
  }
  @MainActor private func journey(sidebar: Bool, uncued: Bool = false, listening: Bool = false) async throws {
    let defaults = UserDefaults.standard
    let previous = defaults.object(forKey: ReadingSize.preference)
    defaults.set(sidebar ? 19 : 22, forKey: ReadingSize.preference)
    defer {
      if let previous {
        defaults.set(previous, forKey: ReadingSize.preference)
      } else {
        defaults.removeObject(forKey: ReadingSize.preference)
      }
    }
    let output = ProcessInfo.processInfo.environment["STUDY_PREVIEW_FOLDER"].map {
      URL(fileURLWithPath: $0)
    }

    _ = NSApplication.shared
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppHost(libraryRoot: folder)
    model.open(true)
    let store = try XCTUnwrap(model.store)
    if listening {
      // PCM WAV: one tenth of one second of silence, without using student's devices to record.
      var wave = Data("RIFF".utf8)
      func word<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { wave.append(contentsOf: $0) }
      }
      word(UInt32(1636)); wave.append(contentsOf: "WAVEfmt ".utf8); word(UInt32(16))
      word(UInt16(1)); word(UInt16(1)); word(UInt32(8000)); word(UInt32(16000))
      word(UInt16(2)); word(UInt16(16)); wave.append(contentsOf: "data".utf8)
      word(UInt32(1600)); wave.append(Data(repeating: 0, count: 1600))
      let file = folder.appendingPathComponent("fixture.wav")
      try wave.write(to: file)
      let asset = try store.importFile(file)
      let q = StudyQuestion(kind: "听力", passage: "Listen again for the silver ticket.", prompt: "Where will they meet?",
                            options: ["The west gate.", "The east gate."], studentAnswer: "B", answer: "A",
                            skill: "听力改口", confirmed: true, audioFile: asset)
      try store.commit(StudyData(questions: [q]))
    }
    let view = NSHostingView(
      rootView: ShellView(host: model).environmentObject(store).frame(width: 1180, height: 860)
        .studyTheme())
    let window = NSWindow(
      contentRect: NSRect(x: -12800, y: -12800, width: 1180, height: 860), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.contentView = view
    window.orderBack(nil)
    window.setFrameOrigin(NSPoint(x: -12800, y: -12800))
    defer { window.orderOut(nil) }
    func inspect(_ name: String) async throws -> [(String, NSPoint)] {
      try await Task.sleep(nanoseconds: 160_000_000)
      view.layoutSubtreeIfNeeded()
      let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: rep)
      if let output {
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(
          to: output.appendingPathComponent(name + ".png"))
      }
      let req = VNRecognizeTextRequest()
      req.recognitionLanguages = ["zh-Hans", "en-US"]
      req.usesLanguageCorrection = false
      try VNImageRequestHandler(cgImage: try XCTUnwrap(rep.cgImage)).perform([req])
      return (req.results ?? []).map {
        (
          $0.topCandidates(1).first?.string ?? "",
          NSPoint(
            x: $0.boundingBox.midX * view.bounds.width, y: $0.boundingBox.midY * view.bounds.height)
        )
      }
    }
    func click(_ target: NSPoint) throws {
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try XCTUnwrap(
          NSEvent.mouseEvent(
            with: type, location: target, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        window.sendEvent(event)
      }
    }
    func find(_ title: String, _ fields: [(String, NSPoint)]) throws -> NSPoint {
      try XCTUnwrap(
        fields.first { $0.0.contains(title) }?.1,
        "没有找到 " + title + "；界面显示 " + fields.map { $0.0 }.joined(separator: " / "))
    }
    let home = try await inspect("student-home")
    if listening {
      try click(find("今日练习", home.filter { $0.1.x < 182 }))
      let planned = try await inspect("listening-plan")
      try click(find("开始这组练习", planned))
      let screen = try await inspect("listening-question")
      let visible = screen.map { $0.0 }.joined(separator: " ")
      XCTAssertTrue(visible.contains("Where will they meet"))
      XCTAssertFalse(visible.contains("silver ticket"))
      try click(find("The west gate", screen))
      let selected = try await inspect("listening-selected")
      try click(find("提交答案", selected))
      XCTAssertTrue(store.data.attempts.isEmpty, "播放前误记为听力作答")
      try click(find("播放听力", selected))
      let heard = try await inspect("listening-played")
      try click(find("提交答案", heard))
      let feedback = try await inspect("listening-feedback")
      _ = try find("silver ticket", feedback)
      XCTAssertEqual(store.data.attempts.count, 1)
      return
    }
    if uncued {
      try click(find("今日练习", home.filter { $0.1.x < 182 }))
      let daily = try await inspect("uncued-daily")
      try click(find("开始小测", daily))
      let question = try await inspect("uncued-question")
      let visible = question.map { $0.0 }.joined(separator: " ")
      for leak in ["范围限定", "考点提示", "参考答案", "对应错题", "写一句订正"] {
        XCTAssertFalse(visible.contains(leak), "作答前看到了" + leak)
      }
      try click(find("Most respondents", question))
      let selected = try await inspect("uncued-selected")
      try click(find("猜答", selected))
      try click(find("提交答案", selected))
      let feedback = try await inspect("uncued-feedback")
      _ = try find("参考答案", feedback)
      let saved = try XCTUnwrap(store.data.attempts.first)
      XCTAssertEqual(saved.mode, UncuedCheck.mode)
      XCTAssertTrue(saved.correct && saved.guessed && !saved.hinted)
      return
    }
    if sidebar {
      try click(find("七天学习单", home))
      let week = try await inspect("week-navigation")
      try click(find("做专项练习", week))
      let focus = try await inspect("specialist-navigation")
      _ = try find("薄弱考点专项", focus)
      try click(find("真题与出题", focus))
      let author = try await inspect("author-navigation")
      try click(find("今日练习", author.filter { $0.1.x < 182 }))
      let final = try await inspect("daily-navigation")
      XCTAssertFalse(
        final.contains { $0.1.x > 182 && $0.0.contains("薄弱考点专项") }, "普通侧栏入口串用了上一个页面的专项")
      return
    }
    try click(find("开始短练", home))
    let question = try await inspect("student-question")
    let choice = try find("Every member", question)
    try click(choice)
    let selected = try await inspect("student-selected")
    try click(find("提交答案", selected))
    let feedback = try await inspect("student-feedback")
    XCTAssertEqual(store.data.attempts.count, 1)
    _ = try find("参考", feedback)
    try click(find("写一句订正", feedback))
    try await Task.sleep(nanoseconds: 180_000_000)
    XCTAssertNotNil(window.attachedSheet)

  }
}
