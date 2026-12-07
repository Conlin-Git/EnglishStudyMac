import XCTest

@testable import EnglishStudy

final class AuthoringQualityTests: XCTestCase {
  private func example() -> (StudyQuestion, StudyData) {
    let s = ExamSource(
      title: "真题参照 · 阅读 A 第 22 题", year: "2025", url: "https://example.org/paper", notes: "限制对象")
    let root = StudyQuestion(
      prompt: "Which group was invited?", studentAnswer: "B", answer: "A", skill: "限定范围",
      confirmed: true)
    var q = StudyQuestion(
      passage: "Only pupils in the Saturday class got a map.", prompt: "Who received the map?",
      options: ["Every pupil.", "Pupils in the Saturday class.", "Only class leaders."],
      answer: "B", explanation: "Only 限定对象为周六班。", skill: "限定范围", origin: "原创", parentID: root.id,
      sourceID: s.id)
    var review = QuestionQualityRecord()
    review.locator = "2025 全国卷阅读A篇第22题"
    review.method = "保留范围限定词和指代对象"
    review.excerpt = "Only pupils in the Saturday class"
    review.distractors = ["A": "扩大到全体学生", "C": "无班干部依据"]
    q.quality = review
    return (q, StudyData(questions: [root], sources: [s]))
  }
  private func blind(_ q: inout StudyQuestion, in data: StudyData) {
    let digest = QuestionQuality.digest(q, data: data)
    q.quality?.blind = QualityBlindReview(
      answer: q.answer.components(separatedBy: "|")[0], reasoning: "根据题面独立定位限制条件。", solver: "核验者甲",
      digest: digest)
  }
  func testDraftAndLegacyCheckboxCannotPublish() throws {
    var (q, data) = example()
    q.confirmed = true
    q.quality = nil
    q.authorReview = "已核对"
    XCTAssertFalse(QuestionQuality.eligible(q, data: data))
    XCTAssertThrowsError(try QuestionQuality.publish(&q, reviewer: "甲", data: data))
    q.origin = "真题"
    q.parentID = nil
    q.number = "22"
    data.questions.append(q)
    XCTAssertFalse(QuestionQuality.eligible(q, data: data))
    XCTAssertFalse(
      QuestionQuality.countsAsLearningEvidence(
        Attempt(questionID: q.id, parentID: data.questions[0].id), data: data))
  }
  func testVisibleAnswerDisclosureAndRationaleCoverage() throws {
    var (q, d) = example()
    q.options = ["答案：B", "B", "B"]
    q.answer = "Z"
    q.quality?.excerpt = "made up phrase"
    q.quality?.distractors = [:]
    let result = QuestionQuality.issues(q, in: d)
    for needle in ["答案标记", "重复选项", "字母", "逐字定位", "干扰项"] {
      XCTAssertTrue(result.contains(where: { $0.contains(needle) }), needle)
    }
    q.prompt = "   "
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("可读") }))
    q.prompt = "test"
    q.passage = ""
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("原材料") }))
    q.options = ["A", "---", "C"]
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("空选项") }))
  }
  func testMultipleGrammarAnswersMustBeSupported() throws {
    var (q, d) = example()
    q.kind = "语法填空"
    q.passage = ""
    q.prompt = "Mira likes ___ (read) with her sister."
    q.options = []
    q.answer = "reading"
    q.quality?.excerpt = "like 可以接动名词或不定式"
    q.quality?.alternatives = ""
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("其他填法") }))
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("不定式和动名词") }))
    q.answer = "reading | to read"
    q.quality?.alternatives = "此处可用动名词或不定式。"
    XCTAssertTrue(QuestionQuality.issues(q, in: d).isEmpty)
    blind(&q, in: d)
    try QuestionQuality.publish(&q, reviewer: "乙", data: d)
    XCTAssertTrue(matchesStudyAnswer("to read", q.answer))
  }
  func testBlindMismatchAndEditedContentInvalidateApproval() throws {
    var (q, d) = example()
    XCTAssertTrue(QuestionQuality.issues(q, in: d).isEmpty)
    blind(&q, in: d)
    q.quality?.blind?.answer = "C"
    XCTAssertThrowsError(try QuestionQuality.publish(&q, reviewer: "乙", data: d))
    blind(&q, in: d)
    q.prompt += " Exactly?"
    XCTAssertThrowsError(try QuestionQuality.publish(&q, reviewer: "乙", data: d))
    blind(&q, in: d)
    XCTAssertThrowsError(try QuestionQuality.publish(&q, reviewer: "  ", data: d))
    try QuestionQuality.publish(&q, reviewer: "乙", data: d)
    d.questions.append(q)
    XCTAssertTrue(QuestionQuality.eligible(q, data: d))
    d.sources[0].url = "https://example.org/other"
    XCTAssertFalse(QuestionQuality.eligible(q, data: d))
  }
  func testDisputesStopPlanningAndPreserveHistory() throws {
    var (q, d) = example()
    let t = Date()
    blind(&q, in: d)
    try QuestionQuality.publish(&q, reviewer: "乙", data: d, at: t)
    let old = q
    var a = Attempt(questionID: q.id, parentID: q.parentID!)
    a.date = t.addingTimeInterval(1)
    d.attempts = [a]
    d.questions.append(q)
    XCTAssertTrue(QuestionQuality.countsAsLearningEvidence(a, data: d))
    try QuestionQuality.withdraw(&q, reason: "同伴指出第三项也能成立", at: t.addingTimeInterval(10))
    d.questions[1] = q
    XCTAssertFalse(QuestionQuality.eligible(old, data: d))
    XCTAssertFalse(QuestionQuality.countsAsLearningEvidence(a, data: d))
    XCTAssertEqual(d.attempts.count, 1)
    XCTAssertEqual(d.questions[1].quality?.state, .withdrawn)
    blind(&q, in: d)
    try QuestionQuality.publish(&q, reviewer: "丙", data: d, at: t.addingTimeInterval(12))
    d.questions[1] = q
    XCTAssertTrue(QuestionQuality.eligible(q, data: d))
    XCTAssertFalse(QuestionQuality.countsAsLearningEvidence(a, data: d))
  }
  func testDisputedQuestionIsRemovedFromTargetPracticeAndStalePaperEntry() throws {
    var (q, data) = example()
    blind(&q, in: data)
    try QuestionQuality.publish(&q, reviewer: "复核乙", data: data)
    data.questions.append(q)
    let root = data.questions[0]
    let selected = try XCTUnwrap(
      StudyPlanner.makePlan(data, focusID: root.id).first(where: { $0.id == q.id }))
    let oldSheet = PracticeSheet(entries: [PaperEntry(parentID: root.id, questionID: q.id)])
    data.paperSheets = [oldSheet]
    try QuestionQuality.withdraw(&q, reason: "题意曾存在争议")
    data.questions[1] = q
    XCTAssertFalse(StudyPlanner.available(selected, in: data))
    XCTAssertFalse(StudyPlanner.makePlan(data, focusID: root.id).contains(where: { $0.id == q.id }))
    XCTAssertNil(
      StudyPlanner.record(
        selected, response: "B", hinted: false, guessed: false, manualCorrect: nil, onPaper: true,
        into: &data))
    XCTAssertEqual(data.paperSheets.first, oldSheet)
  }
  func testLegacyDatabaseDecodesBeforeQualityTrackingAndMismatchedBlindIsNotTrusted() throws {
    var (q, data) = example()
    blind(&q, in: data)
    try QuestionQuality.publish(&q, reviewer: "复核乙", data: data)
    var row = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as? [String: Any])
    row.removeValue(forKey: "quality")
    let legacy = try JSONDecoder().decode(
      StudyQuestion.self, from: JSONSerialization.data(withJSONObject: row))
    XCTAssertNil(legacy.quality)
    XCTAssertFalse(QuestionQuality.eligible(legacy, data: data))
    q.quality?.blind?.answer = "A"
    XCTAssertFalse(QuestionQuality.eligible(q, data: data))
  }
  func testBuiltInWithdrawalCannotBeBypassedByRegeneratingForAnotherParent() throws {
    var (_, d) = example()
    let item = try XCTUnwrap(OfflineExercise.all.first)
    var root2 = d.questions[0]
    root2.id = UUID()
    d.questions.append(root2)
    var q = item.question(for: d.questions[0])
    let second = item.question(for: root2)
    XCTAssertTrue(QuestionQuality.eligible(q, data: d))
    try QuestionQuality.withdraw(&q, reason: "待核对")
    d.questions.append(q)
    XCTAssertFalse(QuestionQuality.eligible(second, data: d))
    XCTAssertFalse(QuestionQuality.eligible(item.question(for: d.questions[0]), data: d))
  }
  func testAuthenticNeedsReferenceAndSpecificLocator() {
    var (q, d) = example()
    q.origin = "真题"
    q.parentID = nil
    q.sourceID = nil
    q.number = ""
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("原卷勘对") }))
    q.number = "22"
    q.sourceID = d.sources[0].id
    XCTAssertTrue(QuestionQuality.issues(q, in: d).isEmpty)
    var other = q
    other.id = UUID()
    other.prompt = "How many pupils?"
    d.questions.append(other)
    XCTAssertTrue(QuestionQuality.issues(q, in: d).isEmpty)
    d.questions[1].prompt = q.prompt
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains(where: { $0.contains("重复") }))
  }
}
