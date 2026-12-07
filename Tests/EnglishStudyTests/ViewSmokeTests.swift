import AppKit
import SwiftUI
import XCTest

@testable import EnglishStudy

final class ViewSmokeTests: XCTestCase {
  @MainActor func testMinimumSizeWindowIncludesNavigationAndWorkspace() throws {
    _ = NSApplication.shared
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let app = AppHost(libraryRoot: temporary)
    app.open(true)
    let store = try XCTUnwrap(app.store)
    let shell = ShellView(host: app).environmentObject(store).frame(width: 980, height: 650)
      .studyTheme()
    let view = NSHostingView(rootView: shell)
    let window = NSWindow(
      contentRect: NSRect(x: -1600, y: 0, width: 980, height: 650),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(view.fittingSize, NSSize(width: 980, height: 650))
    XCTAssertFalse(StudyCursorCoordinator.shared.claims(window, at: NSPoint(x: 184, y: 3)))
    if let folder = ProcessInfo.processInfo.environment["STUDY_PREVIEW_FOLDER"] {
      let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: rep)
      let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("window.png"))
    }
  }

  @MainActor func testMainStudyViewsLayOutWithPersonalHistory() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root)
    try SampleBook.prepareProfile(store)
    let target = try XCTUnwrap(store.data.questions.first(where: { $0.isMistake })).id
    let views: [(String, AnyView)] = [
      ("home", AnyView(HomeView(demo: true, openDemo: {}, select: { _ in }, openExam: { _ in }, startShort: { _ in }, findMaterial: { _ in }))),
      (
        "week",
        AnyView(WeeklyPlanView(openPractice: { _ in }, openCoverage: {}, openAuthor: { _ in }))
      ),
      ("intake", AnyView(IntakeView())),
      ("library", AnyView(LibraryView())),
      ("weakness", AnyView(WeaknessView(onPractice: { _ in }, onAuthor: { _ in }))),
      ("practice", AnyView(PracticeView(focusID: target))),
      ("author", AnyView(AuthoringView(focusID: target))),
      ("report", AnyView(ReportView())),
    ]
    for (name, view) in views {
      let host = NSHostingView(
        rootView: view.environmentObject(store).frame(width: 980, height: 740).studyTheme())
      let window = NSWindow(
        contentRect: CGRect(x: -2000, y: 0, width: 980, height: 740), styleMask: .borderless,
        backing: .buffered, defer: false)
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      XCTAssertGreaterThanOrEqual(host.bounds.width, 980, name)
      if let folder = ProcessInfo.processInfo.environment["STUDY_PREVIEW_FOLDER"] {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
      }
      window.orderOut(nil)
    }
  }
}
