import XCTest

@testable import EnglishStudy

final class StudentJourneyTests: XCTestCase {
  @MainActor func testHomeShortTaskRecordsOnlyRealAttemptsAndReopens() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try StudyStore(root: folder)
    XCTAssertEqual(store.data.exams.count, 0)
    guard
      case .checkPapers = StudentStart.assess(store.learningData, coverage: store.coverageCounts)
    else {
      return XCTFail("空题库应先核对试卷")
    }
    try SampleBook.prepareProfile(store)
    guard
      case .practice(let group) = StudentStart.assess(
        store.learningData, coverage: store.coverageCounts)
    else {
      return XCTFail("已核演示错题应能开始短练")
    }
    XCTAssertTrue((1...2).contains(group.items.count))
    XCTAssertEqual(
      Set(group.items.compactMap { WeaknessAnalysis.skill(of: $0.root) }),
      Set([try XCTUnwrap(group.skill)]))
    let due = StudyPlanner.makePlan(store.learningData)
    XCTAssertTrue(group.items.allSatisfy { item in due.contains { $0.id == item.id } })
    XCTAssertFalse(group.source.isEmpty)
    let q = try XCTUnwrap(group.items.first)
    var data = store.data
    let attempt = try XCTUnwrap(
      StudyPlanner.record(
        q, response: "A", hinted: false, guessed: true, manualCorrect: nil, onPaper: false,
        into: &data))
    try store.commit(data)
    let reopened = try StudyStore(root: folder)
    XCTAssertEqual(reopened.data.attempts.first?.id, attempt.id)
    if case .practice(let next) = StudentStart.assess(
      reopened.learningData, coverage: reopened.coverageCounts)
    {
      XCTAssertFalse(next.items.contains { $0.id == q.id })
    }
  }

  @MainActor func testHomeSeparatesBlankCorrectMissingAudioAndWaiting() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let store = try StudyStore(root: path)
    try SampleBook.prepare(store)
    let coverage = store.coverageCounts
    var data = store.data
    let now = Date()
    data.questions[0].studentAnswer = data.questions[0].answer
    guard case .noMistakes = StudentStart.assess(data, coverage: coverage, now: now) else {
      return XCTFail("已核全对的卷不应要求添加一道错题")
    }
    data = store.data
    data.questions[0].kind = "听力"
    data.questions[0].skill = "听音定位"
    guard case .needsMaterial = StudentStart.assess(data, coverage: coverage, now: now) else {
      return XCTFail("听力缺音频应提示补材料")
    }
    data = store.data
    let q = try XCTUnwrap(StudyPlanner.makePlan(data, now: now).first)
    _ = try XCTUnwrap(
      StudyPlanner.record(
        q, response: "A", hinted: false, guessed: false, manualCorrect: nil, onPaper: false,
        into: &data, now: now))
    guard case .awaiting(let date) = StudentStart.assess(data, coverage: coverage, now: now) else {
      return XCTFail("订正后应显示下一次到期日")
    }
    XCTAssertGreaterThan(date, now)
  }
}
