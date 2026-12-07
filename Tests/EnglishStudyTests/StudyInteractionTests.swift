import AppKit
import SwiftUI
import XCTest

@testable import EnglishStudy

final class StudyInteractionTests: XCTestCase {
  @MainActor func testNativeCursorRegionsRespectNestingClippingAndWindows() throws {
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: NSRect(x: -1300, y: 0, width: 240, height: 220),
      styleMask: .borderless, backing: .buffered, defer: false)
    let content = try XCTUnwrap(window.contentView)
    let row = StudyCursorMarker(frame: NSRect(x: 20, y: 20, width: 120, height: 80))
    let disabled = StudyCursorMarker(frame: NSRect(x: 35, y: 30, width: 35, height: 35))
    disabled.interactive = false
    content.addSubview(row)
    content.addSubview(disabled)
    let cursor = StudyCursorCoordinator.shared
    XCTAssertTrue(cursor.claims(window, at: NSPoint(x: 25, y: 25)))
    XCTAssertFalse(cursor.claims(window, at: NSPoint(x: 40, y: 40)))
    XCTAssertFalse(cursor.claims(window, at: NSPoint(x: 145, y: 40)))
    XCTAssertNil(row.hitTest(NSPoint(x: 6, y: 6)))
    disabled.isHidden = true
    XCTAssertTrue(cursor.claims(window, at: NSPoint(x: 40, y: 40)))
    row.removeFromSuperview()
    XCTAssertFalse(cursor.claims(window, at: NSPoint(x: 25, y: 25)))

    let clip = NSClipView(frame: NSRect(x: 0, y: 120, width: 90, height: 40))
    clip.documentView = StudyCursorMarker(frame: NSRect(x: 0, y: 0, width: 180, height: 40))
    content.addSubview(clip)
    XCTAssertTrue(cursor.claims(window, at: NSPoint(x: 30, y: 130)))
    XCTAssertFalse(cursor.claims(window, at: NSPoint(x: 120, y: 130)))
    let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 200, height: 90))
    split.isVertical = true
    split.dividerStyle = .thick
    split.addArrangedSubview(NSView(frame: NSRect(x: 0, y: 0, width: 90, height: 90)))
    split.addArrangedSubview(NSView(frame: NSRect(x: 100, y: 0, width: 100, height: 90)))
    content.addSubview(split)
    split.adjustSubviews()
    let dividerX = split.arrangedSubviews[0].frame.maxX + split.dividerThickness / 2
    XCTAssertTrue(cursor.claims(window, at: split.convert(NSPoint(x: dividerX, y: 45), to: nil)))
    XCTAssertFalse(cursor.claims(window, at: split.convert(NSPoint(x: 30, y: 45), to: nil)))
    let other = NSWindow(
      contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
    XCTAssertFalse(cursor.claims(other, at: NSPoint(x: 30, y: 130)))
  }

  @MainActor func testThemedSwiftUIControlsProvideHitTransparentHandRegions() throws {
    _ = NSApplication.shared
    let fixture = VStack(spacing: 8) {
      Button("开始练习") {}
      TextField("录入答案", text: .constant(""))
      StudySelect("分类", selection: .constant(1), options: [(1, "全部")])
      Button("等待核对") {}.disabled(true)
    }.padding(16).frame(width: 220, height: 230).studyTheme()
    let host = NSHostingView(rootView: fixture)
    let window = NSWindow(
      contentRect: NSRect(x: -1300, y: 0, width: 220, height: 230),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    func markers(in view: NSView) -> [StudyCursorMarker] {
      view.subviews.flatMap { child in
        (child as? StudyCursorMarker).map { [$0] } ?? markers(in: child)
      }
    }
    let regions = markers(in: host)
    XCTAssertEqual(regions.filter(\.interactive).count, 3)
    XCTAssertEqual(regions.filter { !$0.interactive }.count, 1)
    for region in regions {
      XCTAssertGreaterThanOrEqual(region.bounds.height, StudyUI.controlHeight)
      let midpoint = NSPoint(x: region.bounds.midX, y: region.bounds.midY)
      XCTAssertNil(region.hitTest(midpoint))
      XCTAssertEqual(
        StudyCursorCoordinator.shared.claims(window, at: region.convert(midpoint, to: nil)),
        region.interactive)
    }
    XCTAssertFalse(StudyCursorCoordinator.shared.claims(window, at: NSPoint(x: 1, y: 1)))
  }
}
