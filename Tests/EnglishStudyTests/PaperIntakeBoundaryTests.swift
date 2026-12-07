import XCTest

@testable import EnglishStudy

final class PaperIntakeBoundaryTests: XCTestCase {
  @MainActor func testPrintedNumberAndChineseKeyboardAnswerRemainOneVerifiedOriginal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root)
    let expected = try ExamCoverage.expectedNumbers("第 ２１ 题，21")
    XCTAssertEqual(expected, ["21"], "卷头复制的编号与阿拉伯数字指同一题")
    let exam = Exam(name: "输入法核对卷", expectedNumbers: expected)
    let paper = PageAsset(examID: exam.id, text: "21. Which option fits? A. One B. Two")
    var question = StudyQuestion(examID: exam.id, number: "第 ２１ 题", prompt: "Which option fits?",
      options: ["One", "Two"], studentAnswer: "ａ", answer: "Ｂ", confirmed: true, pageIDs: [paper.id])
    XCTAssertNil(ExamCoverage.invalidAssessment(question), "中文输入法的全角选项可以核对")
    try store.commit(StudyData(exams: [exam], pages: [paper], questions: [question]))
    let report = ExamCoverage.report(exam: exam, in: store.data)
    XCTAssertEqual(report.rows.map(\.number), ["21"])
    XCTAssertEqual(report.counts.verified, 1)
    XCTAssertEqual(report.counts.confirmedMistakes, 1)
    XCTAssertTrue(IntakeDrafts.collect(exam: exam, pages: [paper], existing: [question]).isEmpty)
    // A library made before the fix can already contain both spellings in one manifest.
    var legacy = exam
    legacy.expectedNumbers = ["第 ２１ 题", "21"]
    XCTAssertEqual(ExamCoverage.report(exam: legacy, in: store.data).rows.map(\.number), ["21"])
    XCTAssertEqual(ExamCoverage.normalizedNumber("第 ５６（１） 题"), "56(1)")
    question.studentAnswer = "Ｚ"
    XCTAssertNotNil(ExamCoverage.invalidAssessment(question))
  }

  @MainActor func testImportingPhotoViaLinkRetainsOriginalAfterExternalMove() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root.appendingPathComponent("library"))
    let original = root.appendingPathComponent("纸卷.png")
    try SampleBook.draw(["21. Who came?", "A. Amy", "B. Thomas"], to: original)
    let bytes = try Data(contentsOf: original)
    let link = root.appendingPathComponent("校卷.png")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
    let key = try store.importFile(link)
    let exam = Exam(name: "原卷图")
    let page = PageAsset(examID: exam.id, file: key, name: "校卷.png")
    try store.commit(StudyData(exams: [exam], pages: [page]))
    try FileManager.default.moveItem(at: original, to: root.appendingPathComponent("已归档.png"))
    XCTAssertEqual(try Data(contentsOf: store.fileURL(key)), bytes, "导入后即使原文件移动仍应能打开原图")
    let backup = root.appendingPathComponent("backup")
    try store.backup(to: backup)
    let target = try StudyStore(root: root.appendingPathComponent("target"))
    try target.restore(from: backup)
    XCTAssertEqual(try Data(contentsOf: target.fileURL(key)), bytes)
  }

  @MainActor func testBackupAndRestoreRepairExistingLinkedAsset() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root.appendingPathComponent("library"))
    try SampleBook.prepare(store)
    let key = try XCTUnwrap(store.data.pages.first?.file)
    let asset = store.fileURL(key)
    let original = root.appendingPathComponent("original.png")
    try FileManager.default.moveItem(at: asset, to: original)
    try FileManager.default.createSymbolicLink(at: asset, withDestinationURL: original)
    let backup = root.appendingPathComponent("backup")
    try store.backup(to: backup)
    let archived = backup.appendingPathComponent("Assets").appendingPathComponent(key)
    XCTAssertFalse((try archived.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == true,
      "旧版题库中的链接附件应复制为能独立恢复的原图")
    try store.restore(from: backup)
    try FileManager.default.removeItem(at: original)
    XCTAssertNoThrow(try IntakeReader.image(asset, index: 0, side: 300))
  }

  @MainActor func testMissingBackupPhotoLeavesHalfPointResultAndZeroSectionIntact() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try StudyStore(root: root.appendingPathComponent("source"))
    try SampleBook.prepare(source)
    let archive = root.appendingPathComponent("archive")
    try source.backup(to: archive)
    let key = try XCTUnwrap(source.data.pages.first?.file)
    try FileManager.default.removeItem(at: archive.appendingPathComponent("Assets").appendingPathComponent(key))
    let target = try StudyStore(root: root.appendingPathComponent("target"))
    var input = ScoreInput(nil)
    input.earned = "０．５"
    input.maximum = "5"
    input.source = "批改小卷"
    input.lines = [.init(category: .grammar, earned: "0", maximum: "2.5")]
    let existing = Exam(name: "课堂小卷", score: try input.validated())
    try target.commit(StudyData(exams: [existing]))
    XCTAssertThrowsError(try target.restore(from: archive))
    let reopened = try StudyStore(root: target.root)
    XCTAssertEqual(reopened.data.exams, [existing])
    XCTAssertTrue(reopened.data.pages.isEmpty)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.root.appendingPathComponent("Assets").path), [])

    let empty = try StudyStore(root: root.appendingPathComponent("empty"))
    let emptyArchive = root.appendingPathComponent("emptyArchive")
    try empty.backup(to: emptyArchive)
    try reopened.restore(from: emptyArchive)
    XCTAssertEqual(try StudyStore(root: reopened.root).data, empty.data)
  }
}
