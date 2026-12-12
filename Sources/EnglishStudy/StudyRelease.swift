import CryptoKit
import Darwin
import Foundation

struct UpdateIssue: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct StudyVersion: Comparable {
  private let parts: [Int]

  init?(_ text: String) {
    let fields = text.split(separator: ".", omittingEmptySubsequences: false)
    guard (1...3).contains(fields.count) else { return nil }
    var values: [Int] = []
    for field in fields {
      guard !field.isEmpty, field.utf8.allSatisfy({ (48...57).contains($0) }),
            let value = Int(field) else { return nil }
      values.append(value)
    }
    parts = values + Array(repeating: 0, count: 3 - values.count)
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.parts.lexicographicallyPrecedes(rhs.parts)
  }
}

struct StudyRelease: Decodable {
  static let repository = "Conlin-Git/EnglishStudyMac"
  static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
  static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!
  struct Asset: Decodable {
    let name: String
    let digest: String?
  }
  let tag_name: String
  let draft: Bool
  let prerelease: Bool
  let body: String?
  let assets: [Asset]

  var versionText: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }

  func available(after installed: String) throws -> Bool {
    guard !draft, !prerelease else { throw UpdateIssue("此发布尚未成为正式版。") }
    guard let latest = StudyVersion(versionText), let current = StudyVersion(installed) else {
      throw UpdateIssue("无法识别版本号，请在发布页核对版本。")
    }
    return latest > current
  }

  func archive() throws -> (url: URL, hash: String) {
    guard StudyVersion(versionText) != nil,
          let asset = assets.first(where: { $0.name == "Shiti-macOS-arm64.zip" }),
          let digest = asset.digest, digest.hasPrefix("sha256:") else {
      throw UpdateIssue("发布页尚未提供完整的安装包和校验值。")
    }
    let hash = String(digest.dropFirst(7))
    guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
      throw UpdateIssue("安装包校验值格式有误。")
    }
    let root = URL(string: "https://github.com/\(Self.repository)/releases/download/")!
    return (root.appendingPathComponent(tag_name).appendingPathComponent(asset.name), hash)
  }

  static func fetch() async throws -> Self {
    var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("EnglishStudyMac", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode
    if status == 404 { throw UpdateIssue("暂时没有公开的正式版。") }
    guard status == 200 else { throw UpdateIssue("GitHub 暂时无法提供更新（HTTP \(status ?? 0)）。") }
    return try JSONDecoder().decode(Self.self, from: data)
  }

  func stage(in folder: URL, bundleID: String) async throws -> URL {
    let asset = try archive()
    let (file, response) = try await URLSession.shared.download(from: asset.url)
    defer { try? FileManager.default.removeItem(at: file) }
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateIssue("下载失败，请稍后重试。") }
    try await UpdateSignature.verify(file, from: asset.url)
    return try verifyAndUnpack(file, hash: asset.hash, in: folder, bundleID: bundleID)
  }

  func verifyAndUnpack(_ file: URL, hash: String, in folder: URL, bundleID: String) throws -> URL {
    let data = try Data(contentsOf: file, options: .mappedIfSafe)
    let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard actual == hash else { throw UpdateIssue("下载内容与 GitHub 发布的校验值不符。") }
    try Self.run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path])
    let app = folder.appendingPathComponent("拾题.app")
    guard let bundle = Bundle(url: app), bundle.bundleIdentifier == bundleID,
          let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          let expected = StudyVersion(versionText), StudyVersion(version) == expected,
          let binary = bundle.executableURL, FileManager.default.isExecutableFile(atPath: binary.path)
    else { throw UpdateIssue("安装包里的应用标识或版本与本次发布不符。") }
    try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    try UpdateSignature.verifyIdentity(of: app)
    return app
  }

  private static func run(_ executable: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw UpdateIssue("安装包解压或签名校验失败。") }
  }

  // 同一卷内原子交换。交换失败时，现有应用仍在原处。
  static func exchange(_ staged: URL, with target: URL) throws {
    guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
  }
}
