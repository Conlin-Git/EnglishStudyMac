import AppKit
import SwiftUI

/// Cursor-only regions never take the hit that belongs to the button, editor or tracking gesture.
struct StudyCursorRegion: NSViewRepresentable {
  @Environment(\.isEnabled) private var enabled
  func makeNSView(context: Context) -> StudyCursorMarker { StudyCursorMarker() }
  func updateNSView(_ view: StudyCursorMarker, context: Context) { view.interactive = enabled }
}

@MainActor final class StudyCursorMarker: NSView {
  var interactive = true {
    didSet {
      if oldValue != interactive { window?.invalidateCursorRects(for: self) }
    }
  }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { StudyCursorCoordinator.shared.add(self) }
  }
  // AppKit can report a visibleRect larger than a non-clipping view on newer macOS.
  var cursorBounds: NSRect { bounds.intersection(visibleRect) }
  override func resetCursorRects() {
    super.resetCursorRects()
    if interactive && !cursorBounds.isEmpty { addCursorRect(cursorBounds, cursor: .pointingHand) }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
    if !cursorBounds.isEmpty {
      addTrackingArea(
        NSTrackingArea(
          rect: cursorBounds, options: [.activeInActiveApp, .cursorUpdate], owner: self,
          userInfo: nil))
    }
  }
  override func cursorUpdate(with event: NSEvent) {
    if let window { StudyCursorCoordinator.shared.refresh(window, at: event.locationInWindow) }
  }
}

@MainActor final class StudyCursorCoordinator {
  static let shared = StudyCursorCoordinator()
  private let markers = NSHashTable<StudyCursorMarker>.weakObjects()
  private var monitor: Any?
  private weak var lastWindow: NSWindow?

  func add(_ marker: StudyCursorMarker) {
    markers.add(marker)
    guard monitor == nil else { return }
    // TextKit and native pickers update their own cursor during dispatch. Apply the app's
    // hand after dispatch, without modifying mouse events, selection, scrolling or focus.
    monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .mouseMoved, .leftMouseDragged, .leftMouseUp, .cursorUpdate, .scrollWheel, .mouseEntered,
      .mouseExited,
    ]) { [weak self] event in
      if let window = event.window {
        DispatchQueue.main.async { [weak self, weak window] in
          guard let window, window.isVisible, window.attachedSheet == nil, NSApp.isActive else {
            return
          }
          self?.refresh(window, at: window.mouseLocationOutsideOfEventStream)
        }
      }
      return event
    }
  }
  func claims(_ window: NSWindow, at point: NSPoint) -> Bool {
    // The most specific region wins if an enabled row contains a disabled control.
    var smallest = CGFloat.greatestFiniteMagnitude
    var result = false
    for marker in markers.allObjects
    where marker.window === window && !marker.isHiddenOrHasHiddenAncestor {
      let rect = marker.cursorBounds
      guard !rect.isEmpty, rect.contains(marker.convert(point, from: nil)) else { continue }
      let area = marker.bounds.width * marker.bounds.height
      if area < smallest || (area == smallest && !marker.interactive) {
        result = marker.interactive
        smallest = area
      }
    }
    if smallest < .greatestFiniteMagnitude { return result }
    // AppKit owns splitter dragging; only override the pointer in the divider itself.
    guard let content = window.contentView,
      markers.allObjects.contains(where: { $0.window === window }),
      let split = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        as? NSSplitView
    else { return false }
    let local = split.convert(point, from: nil)
    let panes = split.arrangedSubviews.filter { !split.isSubviewCollapsed($0) }
    return zip(panes, panes.dropFirst()).contains { lhs, rhs in
      let left = lhs.frame
      let right = rhs.frame
      if split.isVertical {
        return local.x >= min(left.maxX, right.maxX) && local.x < max(left.minX, right.minX)
      }
      return local.y >= min(left.maxY, right.maxY) && local.y < max(left.minY, right.minY)
    }
  }
  func refresh(_ window: NSWindow, at point: NSPoint) {
    if claims(window, at: point) {
      lastWindow = window
      NSCursor.pointingHand.set()
    } else if lastWindow === window {
      lastWindow = nil
      if NSCursor.current == .pointingHand { NSCursor.arrow.set() }
    }
  }
}
