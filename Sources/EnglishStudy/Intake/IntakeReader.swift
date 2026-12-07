import AppKit
import CoreImage
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

enum IntakeFailure: LocalizedError {
  case message(String)
  var errorDescription: String? {
    switch self {
    case .message(let message): return message
    }
  }
}

struct IntakeCandidate: Identifiable {
  let number: String
  let body: String
  let options: [String]
  var kind: String? = nil
  var passage: String = ""
  var id: String { number + body }
}

enum IntakeReader {
  /// Asset names begin with their SHA-256 digest; the filename suffix is only a decoder hint.
  static func alreadyImported(
    _ file: String, index: Int, examID: UUID, role: String, pages: [PageAsset]
  ) -> Bool {
    let digest = file.split(separator: ".", maxSplits: 1).first
    return pages.contains { page in
      page.examID == examID && page.role == role && page.index == index
        && (page.file == file
          || (digest?.count == 64 && page.file.split(separator: ".", maxSplits: 1).first == digest))
    }
  }

  static func count(_ url: URL) throws -> Int {
    if url.pathExtension.lowercased() == "pdf" {
      guard let doc = CGPDFDocument(url as CFURL), doc.isUnlocked, doc.numberOfPages > 0 else {
        throw IntakeFailure.message("无法读取 PDF。请确认文件可打开且已解锁。")
      }
      return doc.numberOfPages
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetCount(source) > 0
    else {
      throw IntakeFailure.message("无法读取照片。支持 HEIC、JPEG、PNG 和 PDF。")
    }
    return 1
  }

  /// Renders a physical page, keeping the original imported file intact.
  static func image(_ url: URL, index: Int, side: Int) throws -> CGImage {
    if url.pathExtension.lowercased() == "pdf" {
      guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: index + 1) else {
        throw IntakeFailure.message("找不到这一页 PDF。")
      }
      let bounds = page.getBoxRect(.cropBox)
      var size = bounds.size
      if abs(page.rotationAngle) % 180 == 90 {
        size = CGSize(width: size.height, height: size.width)
      }
      guard min(size.width, size.height) > 0 else { throw IntakeFailure.message("PDF 页面尺寸无效。") }
      let scale = CGFloat(side) / max(size.width, size.height)
      let w = max(1, Int(size.width * scale))
      let h = max(1, Int(size.height * scale))
      guard
        let ctx = CGContext(
          data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { throw IntakeFailure.message("无法预览此页。") }
      let rect = CGRect(x: 0, y: 0, width: w, height: h)
      ctx.setFillColor(gray: 1, alpha: 1)
      ctx.fill(rect)
      ctx.concatenate(
        page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
      ctx.drawPDFPage(page)
      guard let output = ctx.makeImage() else { throw IntakeFailure.message("PDF 页面绘制失败。") }
      return output
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let cg = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    else { throw IntakeFailure.message("照片解码失败，请重新选择原图。") }
    return cg
  }

  enum OCRMode { case page, correctedPage, twoColumns }
  struct OCRResult {
    let text: String
    let uncertainLines: Int
    var state: String {
      if text.isEmpty { return "失败 · 未识别出文字" }
      return uncertainLines == 0 ? "已识别" : "待校对 · \(uncertainLines) 行低置信文字"
    }
  }

  static func text(_ url: URL, index: Int, rectify: Bool) throws -> String {
    try recognition(url, index: index, mode: rectify ? .correctedPage : .page).text
  }

  static func recognition(_ url: URL, index: Int, mode: OCRMode) throws -> OCRResult {
    if url.pathExtension.lowercased() == "pdf", mode == .page,
      let pdf = PDFDocument(url: url), let s = pdf.page(at: index)?.string,
      s.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20
    {
      return OCRResult(text: s, uncertainLines: 0)
    }
    var cg = try image(url, index: index, side: 3000)
    if mode == .correctedPage { cg = try corrected(cg) }
    let pieces: [CGImage]
    if mode == .twoColumns {
      let mid = cg.width / 2
      guard let left = cg.cropping(to: CGRect(x: 0, y: 0, width: mid, height: cg.height)),
        let right = cg.cropping(to: CGRect(x: mid, y: 0, width: cg.width - mid, height: cg.height))
      else {
        throw IntakeFailure.message("无法按页面中线分栏。")
      }
      pieces = [left, right]
    } else {
      pieces = [cg]
    }
    var lines: [String] = []
    var uncertain = 0
    for piece in pieces {
      let req = VNRecognizeTextRequest()
      req.recognitionLevel = .accurate
      req.recognitionLanguages = ["en-US", "zh-Hans"]
      req.usesLanguageCorrection = false
      try VNImageRequestHandler(cgImage: piece).perform([req])
      for item in req.results ?? [] {
        if let candidate = item.topCandidates(1).first {
          lines.append(candidate.string)
          if candidate.confidence < 0.55 { uncertain += 1 }
        }
      }
    }
    return OCRResult(text: lines.joined(separator: "\n"), uncertainLines: uncertain)
  }

  private static func corrected(_ image: CGImage) throws -> CGImage {
    let req = VNDetectRectanglesRequest()
    req.minimumSize = 0.45
    req.minimumAspectRatio = 0.32
    req.maximumObservations = 1
    try VNImageRequestHandler(cgImage: image).perform([req])
    guard let r = req.results?.first else { throw IntakeFailure.message("未找到完整纸张四角，请用普通识别或重新拍摄。") }
    let input = CIImage(cgImage: image)
    func vector(_ point: CGPoint) -> CIVector {
      CIVector(x: point.x * input.extent.width, y: point.y * input.extent.height)
    }
    let result = input.applyingFilter(
      "CIPerspectiveCorrection",
      parameters: [
        "inputTopLeft": vector(r.topLeft), "inputTopRight": vector(r.topRight),
        "inputBottomLeft": vector(r.bottomLeft), "inputBottomRight": vector(r.bottomRight),
      ])
    guard let output = CIContext().createCGImage(result, from: result.extent) else {
      throw IntakeFailure.message("无法校正纸张，请用普通识别。")
    }
    return output
  }

  static func candidates(_ text: String) -> [IntakeCandidate] {
    let text = text.precomposedStringWithCompatibilityMapping
    let pattern =
      #"(?m)^[ \t]*(?:第[ \t]*)?([0-9]{1,3}(?:\([0-9]{1,2}\))?)[ \t]*(?:[.、):](?![0-9])|题[.、):]?)\s*(?=\S)"#
    let re = try! NSRegularExpression(pattern: pattern)
    let s = text as NSString
    let hits = re.matches(in: text, range: NSRange(location: 0, length: s.length))
    // Printed grammar cloze numbers sit inside the sentence. Vision can omit the underline
    // and split immediately before the parenthesized cue word.
    let inlineRE = try! NSRegularExpression(
      pattern:
        #"(?<![A-Za-z0-9])([1-9][0-9]{0,2})[ \t]*(?:(?:_{2,}|[＿﹍]{2,})(?:\s*\([A-Za-z][A-Za-z -]{0,30}\))?|\n[ \t]*\([A-Za-z][A-Za-z -]{0,30}\))"#
    )
    let inline = inlineRE.matches(in: text, range: NSRange(location: 0, length: s.length)).filter {
      match in
      !hits.contains { NSIntersectionRange($0.range, match.range).length > 0 }
    }
    let gaps: [(Int, IntakeCandidate)] = inline.map { match in
      let number = s.substring(with: match.range(at: 1))
      let before = s.substring(to: match.range.location) as NSString
      let punctuation = CharacterSet(charactersIn: ".!?。！？")
      let previous = before.rangeOfCharacter(from: punctuation, options: .backwards)
      let start = previous.location == NSNotFound ? 0 : NSMaxRange(previous)
      let after = s.substring(from: NSMaxRange(match.range)) as NSString
      let next = after.rangeOfCharacter(from: punctuation)
      let end = next.location == NSNotFound ? s.length : NSMaxRange(match.range) + NSMaxRange(next)
      let sentence = s.substring(with: NSRange(location: start, length: end - start))
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(
          of: #"(?<![A-Za-z0-9])([1-9][0-9]{0,2})[ \t]*\n[ \t]*(?=\([A-Za-z])"#,
          with: "$1 ____ ", options: .regularExpression)
      return (
        match.range.location,
        IntakeCandidate(
          number: number, body: "请填写第 " + number + " 空。", options: [], kind: "语法填空",
          passage: sentence
        )
      )
    }
    let numbered: [(Int, IntakeCandidate)] = hits.enumerated().compactMap { index, hit in
      let start = NSMaxRange(hit.range)
      let end = index + 1 < hits.count ? hits[index + 1].range.location : s.length
      let part = s.substring(with: NSRange(location: start, length: end - start))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let optionRE = try! NSRegularExpression(pattern: #"(?m)(?:^|\s)([A-G])[.．、)）]\s*"#)
      let block = part as NSString
      let opts = optionRE.matches(in: part, range: NSRange(location: 0, length: block.length))
      let first = opts.first?.range.location ?? block.length
      let body = block.substring(to: first).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !body.isEmpty else { return nil }
      let options = opts.enumerated().map { i, m in
        let from = NSMaxRange(m.range)
        let to = i + 1 < opts.count ? opts[i + 1].range.location : block.length
        return block.substring(with: NSRange(location: from, length: to - from)).trimmingCharacters(
          in: .whitespacesAndNewlines)
      }
      let labels = opts.map { block.substring(with: $0.range(at: 1)) }
      // Preserve non-standard or incomplete sets as plain text to prevent shifting an answer label.
      let valid =
        labels == Array(["A", "B", "C", "D", "E", "F", "G"].prefix(labels.count))
        && options.allSatisfy { !$0.isEmpty }
      return (
        hit.range.location,
        IntakeCandidate(
          number: ExamCoverage.normalizedNumber(s.substring(with: hit.range(at: 1))),
          body: valid ? body : part,
          options: valid ? options : [])
      )
    }
    return (numbered + gaps).sorted { $0.0 < $1.0 }.map { $0.1 }
  }

  /// Returns all explicit answer evidence. A question mark preserves an uncertain or conflicting mark.
  /// Unnumbered prose and the article "A" at the start of a sentence are not answer keys.
  static func answerEvidence(_ text: String) -> [String: Set<String>] {
    let normalized = text.precomposedStringWithCompatibilityMapping.uppercased()
    let singles = try! NSRegularExpression(
      pattern:
        #"(?<![0-9A-Z])(?:第[ \t]*)?([0-9]{1,3}(?:\([0-9]{1,2}\))?)(?:[ \t]*题)?[ \t]*(?:[.、:)-][ \t]*)?([A-G?]{1,7}(?:[ \t]*[,、;/|][ \t]*[A-G?](?![A-Z]))*)(?=[ \t]*(?:$|[,，;；、|]|(?:第[ \t]*)?[0-9]{1,3}(?:题|[.、:)]|[ \t]*[A-G?])))"#
    )
    let grouped = try! NSRegularExpression(
      pattern:
        #"(?<![0-9])([0-9]{1,3})[ \t]*[-~–—至][ \t]*([0-9]{1,3})[ \t]*[:.]?[ \t]*([A-G?](?:[ \t]*[A-G?])*)(?=[ \t]*(?:$|[,，;；、|]|[0-9]))"#
    )
    var output: [String: Set<String>] = [:]
    for line in normalized.components(separatedBy: .newlines) {
      let source = line as NSString
      let range = NSRange(location: 0, length: source.length)
      var covered: [NSRange] = []
      for match in grouped.matches(in: line, range: range) {
        covered.append(match.range)
        guard let start = Int(source.substring(with: match.range(at: 1))),
          let end = Int(source.substring(with: match.range(at: 2))), end >= start, end - start < 100
        else { continue }
        let chars = source.substring(with: match.range(at: 3)).filter { !$0.isWhitespace }
        let values =
          chars.count == end - start + 1
          ? Array(chars) : Array(repeating: "?" as Character, count: end - start + 1)
        for (offset, letter) in values.enumerated() {
          output[String(start + offset), default: []].insert(String(letter))
        }
      }
      for match in singles.matches(in: line, range: range)
      where !covered.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
        let number = ExamCoverage.normalizedNumber(source.substring(with: match.range(at: 1)))
        let value = source.substring(with: match.range(at: 2))
        output[String(number), default: []].insert(value.count == 1 ? value : "?")
      }
    }
    return output
  }

  static func evidence(on page: PageAsset) -> [String: Set<String>] {
    let values = answerEvidence(page.text)
    // Keep the number on the ledger but withhold an automatic assignment until the page is checked.
    if page.state.contains("低置信") || page.state.hasPrefix("失败") {
      return values.mapValues { $0.union(["?"]) }
    }
    return values
  }

  static func answerPairs(_ text: String) -> [String: String] {
    answerEvidence(text).compactMapValues { values in
      guard values.count == 1, let value = values.first, value != "?" else { return nil }
      return value
    }
  }

  /// The user marks the top-left and bottom-right cell centers of a regular A-D/A-G matrix.
  static func marks(
    _ image: CGImage, first: CGPoint, last: CGPoint, rows: Int, columns: Int, start: Int,
    questionsAcross: Bool = false
  ) throws -> String {
    let horizontalCount = questionsAcross ? rows : columns
    let verticalCount = questionsAcross ? columns : rows
    guard rows > 0, rows <= 100, (2...7).contains(columns),
      horizontalCount == 1 || last.x > first.x,
      verticalCount == 1 || last.y > first.y
    else { throw IntakeFailure.message("请按从左上到右下的顺序标记两个选项中心。") }
    let w = image.width
    let h = image.height
    var pixels = [UInt8](repeating: 255, count: w * h)
    try pixels.withUnsafeMutableBytes { buffer in
      guard
        let ctx = CGContext(
          data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { throw IntakeFailure.message("无法分析填涂区域。") }
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    let dx =
      horizontalCount == 1 ? 0 : (last.x - first.x) * CGFloat(w) / CGFloat(horizontalCount - 1)
    let dy = verticalCount == 1 ? 0 : (last.y - first.y) * CGFloat(h) / CGFloat(verticalCount - 1)
    let spacing = [dx, dy].filter { $0 > 0 }.min() ?? 1
    let radius = max(1, Int(spacing * 0.18))
    func darkness(_ x: Int, _ y: Int) -> Double {
      let x0 = max(0, x - radius)
      let x1 = min(w - 1, x + radius)
      let y0 = max(0, y - radius)
      let y1 = min(h - 1, y + radius)
      guard x0 <= x1, y0 <= y1 else { return 0 }
      var dark = 0
      var total = 0
      for row in y0...y1 {
        for col in x0...x1 {
          if pixels[row * w + col] < 140 { dark += 1 }
          total += 1
        }
      }
      return Double(dark) / Double(total)
    }
    return (0..<rows).map { row in
      let ranked = (0..<columns).map { col in
        let x = Int(first.x * CGFloat(w) + CGFloat(questionsAcross ? row : col) * dx)
        let y = Int(first.y * CGFloat(h) + CGFloat(questionsAcross ? col : row) * dy)
        return (col, darkness(x, y))
      }.sorted { $0.1 > $1.1 }
      let letter =
        ranked[0].1 >= 0.38 && ranked[1].1 < 0.33 && ranked[0].1 - ranked[1].1 > 0.22
        ? String("ABCDEFG".dropFirst(ranked[0].0).first!) : "?"
      return "\(start+row). \(letter)"
    }.joined(separator: "\n")
  }
}
