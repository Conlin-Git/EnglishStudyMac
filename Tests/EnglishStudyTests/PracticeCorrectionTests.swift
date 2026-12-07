import XCTest

@testable import EnglishStudy

final class PracticeCorrectionTests: XCTestCase {
  @MainActor func testReviewAfterWrongAndGuessCanBeResumedEditedAndBackedUpWithoutChangingResults()
    throws
  {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let library = dir.appendingPathComponent("library")
    let store = try StudyStore(root: library)
    try SampleBook.prepareProfile(store)
    let plan = StudyPlanner.makePlan(store.learningData)
    let original = try XCTUnwrap(plan.first { $0.question.id == $0.root.id })
    let transfer = try XCTUnwrap(plan.first { $0.fresh })
    var wrong: Attempt?
    var guess: Attempt?
    XCTAssertTrue(
      store.update { data in
        wrong = StudyPlanner.record(
          original, response: original.question.studentAnswer, hinted: false,
          guessed: false, manualCorrect: nil, onPaper: false, into: &data)
        guess = StudyPlanner.record(
          transfer, response: transfer.question.answer, hinted: false,
          guessed: true, manualCorrect: nil, onPaper: true, into: &data)
      })
    let first = try XCTUnwrap(wrong)
    let guessed = try XCTUnwrap(guess)
    XCTAssertEqual(
      Set(PracticeCorrection.entries(in: store.learningData).map(\.id)), [first.id, guessed.id])
    XCTAssertFalse(first.correct)
    XCTAssertTrue(guessed.feedbackTitle(for: transfer.question).contains("猜答"))
    XCTAssertTrue(PracticeCorrection.answer("B", for: original.question).hasPrefix("B. "))
    let before = StudyPlanner.status(for: original.root, in: store.learningData)
    let note = try XCTUnwrap(PracticeReflection(evidence: "  who joined 限定了人群 ", nextAction: ""))
    XCTAssertTrue(store.saveCorrection(note, for: first.id))
    let reopened = try StudyStore(root: library)
    XCTAssertEqual(reopened.data.attempts.first(where: { $0.id == first.id })?.reflection, note)
    XCTAssertNil(reopened.data.attempts.first(where: { $0.id == guessed.id })?.reflection)
    let edited = try XCTUnwrap(PracticeReflection(evidence: note.evidence, nextAction: "先圈出范围词"))
    XCTAssertTrue(reopened.saveCorrection(edited, for: first.id))
    let after = StudyPlanner.status(for: original.root, in: reopened.learningData)
    XCTAssertEqual(before.due, after.due)
    XCTAssertEqual(before.mastered, after.mastered)
    XCTAssertEqual(before.successes, after.successes)
    var expected = first
    expected.reflection = edited
    XCTAssertEqual(reopened.data.attempts.first(where: { $0.id == first.id }), expected)
    XCTAssertEqual(reopened.data.attempts.count, 2)
    try reopened.backup(to: dir.appendingPathComponent("backup"))
    let restored = try StudyStore(root: dir.appendingPathComponent("restored"))
    try restored.restore(from: dir.appendingPathComponent("backup"))
    XCTAssertEqual(restored.data.attempts, reopened.data.attempts)

    // An unresolved original prevents resurfacing its reference answer in either review.
    XCTAssertTrue(
      restored.update { data in
        guard let pos = data.questions.firstIndex(where: { $0.id == original.id }) else { return }
        data.questions[pos].confirmed = false
      })
    XCTAssertFalse(
      PracticeCorrection.entries(in: restored.learningData).contains { $0.id == first.id })
    XCTAssertFalse(restored.saveCorrection(note, for: first.id))
    XCTAssertEqual(restored.data.attempts.first(where: { $0.id == first.id })?.reflection, edited)
  }

  func testLegacyAttemptAndOptionalNoteDoNotCreateFalseMasteryOrFalseTodos() throws {
    let confident = Attempt(questionID: UUID(), parentID: UUID(), correct: true)
    let original = try JSONEncoder().encode(confident)
    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
    XCTAssertNil(fields["reflection"])
    let loaded = try JSONDecoder().decode(Attempt.self, from: original)
    XCTAssertNil(loaded.reflection)
    XCTAssertFalse(loaded.needsCorrection)
    var helped = loaded
    helped.hinted = true
    XCTAssertTrue(helped.needsCorrection)
    XCTAssertTrue(helped.feedbackTitle(for: StudyQuestion()).contains("提示"))
    XCTAssertNil(PracticeReflection(evidence: "  ", nextAction: "\n"))
  }
}
