import XCTest
@testable import EnglishStudy

final class ReleaseTests: XCTestCase {
  private let fixtureDigest = String(repeating: "a", count: 64)
  private func release(_ tag: String, draft: Bool = false, preview: Bool = false,
                       asset: String = "Shiti-macOS-arm64.zip", digest: String? = nil) -> StudyRelease {
    StudyRelease(tag_name: tag, draft: draft, prerelease: preview, body: nil,
                 assets: [.init(name: asset, digest: digest ?? "sha256:" + fixtureDigest)])
  }

  func testNumericVersionOrdering() throws {
    XCTAssertTrue(try release("v1.10").available(after: "1.9.5"))
    XCTAssertFalse(try release("v1.7.0").available(after: "1.7"))
    XCTAssertFalse(try release("1.6").available(after: "1.7"))
  }

  func testInvalidVersionsAndNonfinalReleases() {
    for invalid in ["v", "v1..7", "v1.7b1", "../1", "v1.2.3.4", "+1", "vv1"] {
      XCTAssertThrowsError(try release(invalid).available(after: "1"))
      XCTAssertThrowsError(try release(invalid).archive())
    }
    XCTAssertThrowsError(try release("v2", draft: true).available(after: "1"))
    XCTAssertThrowsError(try release("v2", preview: true).available(after: "1"))
    XCTAssertThrowsError(try release("v2").available(after: ""))
  }

  func testOnlyOfficialArchiveWithGitHubDigest() throws {
    let archive = try release("v1.7").archive()
    XCTAssertEqual(archive.url.absoluteString, "https://github.com/Conlin-Git/EnglishStudyMac/releases/download/v1.7/Shiti-macOS-arm64.zip")
    XCTAssertEqual(archive.hash, fixtureDigest)
    XCTAssertThrowsError(try release("v1.7", asset: "source.zip").archive())
    XCTAssertThrowsError(try release("v1.7", asset: "Shiti-macOS.zip").archive())
    XCTAssertThrowsError(try release("v1.7", digest: "sha256:0").archive())
  }

  func testDamagedDownloadStopsBeforeExtraction() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let file = folder.appendingPathComponent("partial")
    try Data("incomplete".utf8).write(to: file)
    XCTAssertThrowsError(try release("v1.7").verifyAndUnpack(file, hash: fixtureDigest, in: folder, bundleID: "fixture"))
    XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), ["partial"])
  }

  func testAtomicExchangeAndFailurePreserveInstalledApp() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let installed = folder.appendingPathComponent("installed.app")
    let staged = folder.appendingPathComponent("staged.app")
    for (url, value) in [(installed, "old"), (staged, "new")] {
      try fm.createDirectory(at: url, withIntermediateDirectories: false)
      try value.write(to: url.appendingPathComponent("version"), atomically: true, encoding: .utf8)
    }
    try StudyRelease.exchange(staged, with: installed)
    XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("version")), "new")
    XCTAssertEqual(try String(contentsOf: staged.appendingPathComponent("version")), "old")
    XCTAssertThrowsError(try StudyRelease.exchange(folder.appendingPathComponent("missing"), with: installed))
    XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("version")), "new")
  }
}
