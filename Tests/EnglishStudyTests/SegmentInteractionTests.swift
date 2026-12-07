import AppKit
import SwiftUI
import XCTest

@testable import EnglishStudy

final class SegmentInteractionTests: XCTestCase {
  private final class Filter: ObservableObject {
    @Published var value = 0
  }

  private struct Fixture: View {
    @ObservedObject var filter: Filter
    var body: some View {
      StudySegments("筛选", selection: $filter.value, options: [(0, "已确认错题"), (1, "待核对"), (2, "全部原题")])
        .fixedSize().frame(width: 360, height: 80).studyTheme()
    }
  }

  func testFeedbackUsesSystemMotionPreference() {
    for duration in [0.08, 0.12, 0.16] {
      XCTAssertNil(StudyUI.feedbackAnimation(reduceMotion: true, duration: duration))
      XCTAssertNotNil(StudyUI.feedbackAnimation(reduceMotion: false, duration: duration))
    }
  }

  @MainActor func testFilterClicksMoveBorderlessSelection() async throws {
    _ = NSApplication.shared
    let filter = Filter()
    let host = NSHostingView(rootView: Fixture(filter: filter))
    let window = NSWindow(contentRect: NSRect(x: -12800, y: -12800, width: 360, height: 80),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    window.orderBack(nil)
    window.setFrameOrigin(NSPoint(x: -12800, y: -12800))
    defer { window.orderOut(nil) }
    try await Task.sleep(nanoseconds: 120_000_000)
    host.layoutSubtreeIfNeeded()
    func markerFrames(_ view: NSView) -> [NSRect] {
      if view is StudyCursorMarker { return [view.convert(view.bounds, to: nil)] }
      return view.subviews.flatMap { markerFrames($0) }
    }
    let frames = markerFrames(host).sorted { $0.midX < $1.midX }
    XCTAssertEqual(frames.count, 3)
    guard frames.count == 3 else { return }
    func capture() throws -> NSBitmapImageRep {
      let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      return bitmap
    }
    func channels(_ bitmap: NSBitmapImageRep, rect: NSRect, inset: CGFloat) throws -> [CGFloat] {
      let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
      let pixel = try XCTUnwrap(bitmap.colorAt(x: Int((rect.minX + inset) * scale),
                                                y: Int(rect.midY * scale))?.usingColorSpace(.sRGB))
      return [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
    }
    // Use references from this window so display profiles and inactive-window rendering are respected.
    let reference = try capture()
    let selected = try channels(reference, rect: frames[0], inset: 4)
    let surface = try channels(reference, rect: frames[1], inset: 4)
    XCTAssertGreaterThan(surface[0] - selected[0], 0.05)
    for next in [1, 2, 0] {
      let frame = frames[next]
      let point = NSPoint(x: frame.midX, y: frame.midY)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        window.sendEvent(event)
      }
      try await Task.sleep(nanoseconds: 220_000_000)
      XCTAssertEqual(filter.value, next)
      let bitmap = try capture()
      for (index, rect) in frames.enumerated() {
        // Sample the straight edge and adjacent fill, clear of text, corners and focus mark.
        for inset in [0.75, 4.0] {
          let actual = try channels(bitmap, rect: rect, inset: inset)
          for (channel, target) in zip(actual, index == next ? selected : surface) {
            XCTAssertEqual(channel, target, accuracy: 0.02, "筛选 \(index)，边缘偏移 \(inset)")
          }
        }
      }
    }
  }
}
