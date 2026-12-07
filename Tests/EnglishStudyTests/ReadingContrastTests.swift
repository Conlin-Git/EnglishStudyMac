import AppKit
import SwiftUI
import XCTest

@testable import EnglishStudy

final class ReadingContrastTests: XCTestCase {
  func testActualPaperColorsMeetContrastTargets() throws {
    func luminance(_ color: Color) throws -> Double {
      let rgb = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
      func linear(_ channel: CGFloat) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722
        * linear(rgb.blueComponent)
    }
    func contrast(_ a: Color, _ b: Color) throws -> Double {
      let x = try luminance(a)
      let y = try luminance(b)
      return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    for (name, bg) in [
      ("纸面", StudyUI.background), ("卡片", StudyUI.surface), ("悬停", StudyUI.hover),
      ("选中", StudyUI.selected), ("按下", StudyUI.pressed),
    ] {
      let text = try contrast(StudyUI.text, bg)
      let hint = try contrast(StudyUI.secondary, bg)
      let edge = try contrast(StudyUI.border, bg)
      print(String(format: "%@ 正文 %.2f 辅助 %.2f 控件边框 %.2f", name, text, hint, edge))
      XCTAssertGreaterThanOrEqual(text, 7)
      XCTAssertGreaterThanOrEqual(hint, 4.5)
      XCTAssertGreaterThanOrEqual(edge, 3)
    }
    XCTAssertGreaterThanOrEqual(try contrast(StudyUI.surface, StudyUI.primaryHover), 7)
  }
}
