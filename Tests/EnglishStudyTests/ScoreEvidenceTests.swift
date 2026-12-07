import AppKit
import SwiftUI
import XCTest

@testable import EnglishStudy

final class ScoreEvidenceTests: XCTestCase {
  private func entry(_ earned: String = "", _ maximum: String = "", _ parts: [ScoreLineInput] = [])
    -> ScoreInput
  {
    var input = ScoreInput(nil)
    input.source = "教师批改的答题卡第 1 页"
    input.earned = earned
    input.maximum = maximum
    input.lines = parts
    return input
  }

  func testMissingZeroAndAbsenceStayDistinct() throws {
    XCTAssertThrowsError(try entry().validated())
    XCTAssertThrowsError(try entry("", "150").validated())
    let realZero = try entry("０", "１５０").validated()
    XCTAssertEqual(realZero.earned, 0)
    XCTAssertFalse(realZero.absent)
    let justSection = try entry("", "", [.init(category: .practical, earned: "8.5", maximum: "15")])
      .validated()
    XCTAssertNil(justSection.earned)
    XCTAssertNil(justSection.maximum)
    XCTAssertEqual(justSection.lines.first?.lost, Decimal(string: "6.5"))
    var absent = entry("0", "150", [.init(category: .practical, earned: "0", maximum: "15")])
    absent.status = .absent
    let saved = try absent.validated()
    XCTAssertTrue(saved.absent)
    XCTAssertNil(saved.earned)
    XCTAssertNil(saved.maximum)
    XCTAssertTrue(saved.lines.isEmpty)
    var unnamed = entry("90", "150")
    unnamed.source = "   "
    XCTAssertThrowsError(try unnamed.validated())
    unnamed.sourcePageID = UUID()
    XCTAssertNoThrow(try unnamed.validated())
  }

  func testImpossibleAndOverlappingBreakdownsAreRejected() throws {
    for (score, max) in [
      ("90", ""), ("150.5", "150"), ("-1", "150"), ("NaN", "150"), ("1.5x", "150"), ("0", "0"),
      ("2.125", "10"),
    ] {
      XCTAssertThrowsError(try entry(score, max).validated())
    }
    let combined = ScoreLineInput(category: .allReading, earned: "30", maximum: "50")
    let detail = ScoreLineInput(category: .gap, earned: "8", maximum: "12.5")
    XCTAssertThrowsError(try entry("90", "150", [combined, detail]).validated())
    XCTAssertThrowsError(try entry("90", "150", [detail, detail]).validated())
    XCTAssertThrowsError(try entry("10", "150", [combined]).validated())
    XCTAssertThrowsError(try entry("145", "150", [combined]).validated())
    XCTAssertThrowsError(try entry("", "40", [combined]).validated())
    XCTAssertThrowsError(
      try entry("100", "150", [.init(category: .listening, earned: "95", maximum: "150")])
        .validated())
    XCTAssertNoThrow(
      try entry("90", "150", [combined, .init(category: .listening, earned: "20", maximum: "30")])
        .validated())
  }

  func testHistoryUsesRecordedDatesScalesAndSectionBoundaries() throws {
    let base = Date(timeIntervalSince1970: 1_200_000_000)
    func exam(_ name: String, _ day: Int, _ input: ScoreInput) throws -> Exam {
      var e = Exam(name: name, date: base.addingTimeInterval(Double(day) * 86400))
      e.score = try input.validated()
      return e
    }
    let reading = ScoreLineInput(category: .reading, earned: "21", maximum: "37.5")
    let selected = try exam("本月", 10, entry("90", "150", [reading]))
    let sectionOnly = try exam("较近专项", 9, entry("", "", [reading]))
    let past = try exam("上月", 7, entry("88.5", "150", [reading]))
    let small = try exam("小卷", 8, entry("80", "100"))
    let future = try exam("将来", 12, entry("91", "150"))
    let combined = try exam(
      "另一场", 9, entry("90", "150", [.init(category: .allReading, earned: "33", maximum: "50")]))
    var demo = try exam("演示", 9, entry("95", "150"))
    demo.isDemo = true
    var absent = entry()
    absent.status = .absent
    let missed = try exam("缺考", 9, absent)
    let records = [selected, sectionOnly, past, small, future, combined, demo, missed]
    XCTAssertEqual(
      ExamScore.comparable(to: selected, in: records).map(\.name), ["本月", "另一场", "上月"])
    XCTAssertEqual(
      ExamScore.previousLine(
        try XCTUnwrap(selected.score?.lines.first), for: selected, in: records)?.0.name, "较近专项")
    XCTAssertTrue(ExamScore.comparable(to: sectionOnly, in: records).isEmpty)
    XCTAssertTrue(ExamScore.comparable(to: missed, in: records).isEmpty)
  }

  @MainActor func testScoreEditsSurviveRestartAndUseOnlyVerifiedEvidenceFromSameExam() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try StudyStore(root: folder)
    try SampleBook.prepareProfile(store)
    let exam = try XCTUnwrap(store.data.exams.first)
    let original = try XCTUnwrap(
      store.learningData.questions.first { $0.examID == exam.id && $0.isMistake })
    var before = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(exam)) as? [String: Any])
    before.removeValue(forKey: "score")
    XCTAssertNil(
      try JSONDecoder().decode(Exam.self, from: JSONSerialization.data(withJSONObject: before))
        .score)
    let record = try entry("90", "150", [.init(category: .reading, earned: "20", maximum: "37.5")])
      .validated()
    XCTAssertTrue(store.update { $0.exams[0].score = record })
    let reopened = try StudyStore(root: folder)
    XCTAssertEqual(reopened.data.exams[0].score, record)
    let line = try XCTUnwrap(record.lines.first)
    XCTAssertEqual(
      ExamScore.related(line, examID: exam.id, learningData: reopened.learningData).map(\.id),
      [original.id])
    var conflict = try XCTUnwrap(
      reopened.data.pages.first { $0.examID == exam.id && $0.role == "参考答案" })
    conflict.id = UUID()
    conflict.text = original.number + ". A"
    XCTAssertTrue(reopened.update { $0.pages.append(conflict) })
    XCTAssertTrue(
      ExamScore.related(line, examID: exam.id, learningData: reopened.learningData).isEmpty)
    XCTAssertEqual(reopened.data.exams[0].score, record)
    var edit = ScoreInput(record)
    edit.earned = "91.5"
    let updated = try edit.validated()
    XCTAssertTrue(reopened.update { $0.exams[0].score = updated })
    let corrected = try StudyStore(root: folder)
    XCTAssertEqual(corrected.data.exams[0].score?.earned, Decimal(string: "91.5"))
  }
}

extension ScoreEvidenceTests {
  @MainActor func testScoreEditorAndReportFitNarrowStudyWindow() throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root)
    try SampleBook.prepareProfile(store)
    let mark = try entry(
      "90", "150",
      [
        .init(category: .reading, earned: "21.5", maximum: "37.5"),
        .init(category: .practical, earned: "8", maximum: "15"),
      ]
    ).validated()
    XCTAssertTrue(store.update { $0.exams[0].score = mark })
    let exam = try XCTUnwrap(store.data.exams.first)
    let surfaces: [(String, AnyView, CGSize)] = [
      ("editor", AnyView(ScoreEditor(exam: exam)), CGSize(width: 590, height: 510)),
      ("report", AnyView(ReportView()), CGSize(width: 790, height: 640)),
    ]
    for (label, view, size) in surfaces {
      let host = NSHostingView(
        rootView: view.environmentObject(store).frame(width: size.width, height: size.height)
          .studyTheme())
      let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
        defer: false)
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      XCTAssertEqual(host.fittingSize, size, label)
      if let folder = ProcessInfo.processInfo.environment["STUDY_PREVIEW_FOLDER"] {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try image.write(
          to: URL(fileURLWithPath: folder).appendingPathComponent("scores-" + label + ".png"))
      }
    }
  }
}

extension ScoreEvidenceTests {
  @MainActor func testAttendanceAndVerifiedResponsesCannotContradictInEitherOrder() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try StudyStore(root: root)
    var absentInput = entry()
    absentInput.status = .absent
    let absent = try absentInput.validated()
    let e = Exam(name: "月考")
    let second = Exam(name: "另一份卷")
    var q = StudyQuestion(examID: e.id, number: "56")
    q.answer = "went"
    q.studentAnswer = "go"
    q.confirmed = true
    XCTAssertTrue(
      store.update {
        $0.exams = [e, second]
        $0.questions = [q]
      })
    XCTAssertFalse(store.update { $0.exams[0].score = absent })
    XCTAssertTrue(store.notice?.contains("56") == true)
    XCTAssertNil(store.data.exams[0].score)
    XCTAssertTrue(store.update { $0.exams[1].score = absent })
    var manual = StudyQuestion(examID: second.id, number: "应用文")
    manual.manualWrong = false
    manual.confirmed = true
    XCTAssertFalse(store.update { $0.questions.append(manual) })
    XCTAssertEqual(store.data.questions.count, 1)
    manual.confirmed = false
    XCTAssertTrue(store.update { $0.questions.append(manual) })
    XCTAssertFalse(store.update { $0.questions[1].confirmed = true })
    XCTAssertTrue(
      store.update {
        $0.exams[1].score = nil
        $0.questions[1].confirmed = true
      })
    let fresh = try StudyStore(root: root)
    XCTAssertTrue(ExamScore.absenceConflicts(in: fresh.data).isEmpty)
    XCTAssertTrue(fresh.data.questions[1].confirmed)
  }

  @MainActor func testLegacyContradictionRemainsRepairableAndExcludedFromLearning() throws {
    struct LegacyArchive: Codable {
      var version: Int
      var data: StudyData
      var hashes: [String: String]
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = try StudyStore(root: root.appendingPathComponent("original"))
    try SampleBook.prepare(original)
    let archive = root.appendingPathComponent("archive")
    try original.backup(to: archive)
    let file = archive.appendingPathComponent("manifest.json")
    var saved = try JSONDecoder().decode(LegacyArchive.self, from: Data(contentsOf: file))
    var absentInput = entry()
    absentInput.status = .absent
    saved.data.exams[0].score = try absentInput.validated()
    try JSONEncoder().encode(saved).write(to: file)
    let restoredRoot = root.appendingPathComponent("restored")
    let restored = try StudyStore(root: restoredRoot)
    try restored.restore(from: archive)
    let store = try StudyStore(root: restoredRoot)
    let exam = try XCTUnwrap(store.data.exams.first)
    XCTAssertEqual(ExamScore.absenceConflicts(in: store.data)[exam.id]?.count, 1)
    XCTAssertTrue(store.data.questions.contains(where: \.isMistake))
    XCTAssertFalse(store.learningData.questions.contains(where: \.isMistake))
    let unrelated = Exam(name: "随后月考")
    XCTAssertTrue(store.update { $0.exams.append(unrelated) })
    XCTAssertTrue(store.update { $0.questions[0].confirmed = false })
    XCTAssertTrue(ExamScore.absenceConflicts(in: store.data).isEmpty)
    XCTAssertFalse(store.update { $0.questions[0].confirmed = true })
    XCTAssertTrue(
      store.update {
        $0.exams[0].score = nil
        $0.questions[0].confirmed = true
      })
    XCTAssertTrue(store.learningData.questions.contains(where: \.isMistake))
  }
}
