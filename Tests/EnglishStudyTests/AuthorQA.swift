import XCTest

@testable import EnglishStudy

final class AuthorQA: XCTestCase {
  private func fixture() -> (StudyQuestion, StudyData) {
    let root = StudyQuestion(
      number: "1", passage: "On Monday only teachers entered.", prompt: "Who entered?",
      options: ["Teachers", "Pupils"], studentAnswer: "B", answer: "A", skill: "范围限定",
      confirmed: true)
    let source = ExamSource(title: "练习源", url: "https://example.org/practice")
    var q = StudyQuestion(
      passage: "Only club members can use the room.", prompt: "Who can use the room?",
      options: ["Club members", "All visitors"], answer: "A",
      explanation: "Only limits who may enter.",
      skill: "范围限定", origin: "原创", parentID: root.id, sourceID: source.id)
    var r = QuestionQualityRecord()
    r.locator = "练习卷 A 第 1 题"
    r.method = "定位范围"
    r.excerpt = q.passage
    r.distractors = ["B": "范围扩大"]
    q.quality = r
    return (q, StudyData(questions: [root], sources: [source]))
  }
  private func sign(_ q: inout StudyQuestion, _ data: StudyData, _ time: Date = Date()) throws {
    let signature = QuestionQuality.digest(q, data: data)
    q.quality?.blind = QualityBlindReview(
      answer: q.answer, reasoning: "独立核对材料", solver: "甲",
      digest: signature)
    try QuestionQuality.publish(&q, reviewer: "乙", data: data, at: time)
  }

  func testA01PunctuationDistinctAlternativesMayBeReviewed() throws {
    var (q, d) = fixture()
    q.passage = "The dog wagged its tail."
    q.prompt = "Which word in the passage shows possession?"
    q.options = ["its", "it's"]
    q.quality?.excerpt = q.passage
    XCTAssertNoThrow(try sign(&q, d), "its 和 it's 被错误当成重复选项")
  }

  func testA02ListeningCannotBeMasteredWithOnlySilentReading() throws {
    var (_, d) = fixture()
    d.questions[0].kind = "听力"
    d.questions[0].skill = "细节定位"
    let root = d.questions[0]
    let start = Calendar.current.startOfDay(for: Date())
    d.questions[0].correctedAt = start
    guard let first = StudyPlanner.makePlan(d, now: start, focusID: root.id).first else {
      XCTAssertFalse(StudyPlanner.status(for: d.questions[0], in: d, now: start).mastered)
      return
    }
    _ = try XCTUnwrap(
      StudyPlanner.record(
        first, response: first.question.answer, hinted: false, guessed: false, manualCorrect: nil,
        onPaper: false, into: &d, now: start))
    let later = StudyPlanner.nextDay(start, 8)
    guard let second = StudyPlanner.makePlan(d, now: later, focusID: root.id).first else {
      XCTAssertFalse(StudyPlanner.status(for: d.questions[0], in: d, now: later).mastered)
      return
    }
    _ = try XCTUnwrap(
      StudyPlanner.record(
        second, response: second.question.answer, hinted: false, guessed: false, manualCorrect: nil,
        onPaper: false, into: &d, now: later))
    XCTAssertFalse(
      StudyPlanner.status(for: d.questions[0], in: d, now: later).mastered,
      "缺听力音频，实际两组均为 \(first.question.kind)/\(second.question.kind)，听力却记为已掌握")
  }

  func testA03UnrelatedAuthoredSkillIsNotTargetPractice() throws {
    var (q, d) = fixture()
    q.kind = "语法填空"
    q.passage = ""
    q.prompt = "Yesterday she ___ (visit) her aunt."
    q.options = []
    q.answer = "visited"
    q.skill = "一般过去时"
    q.quality?.excerpt = "Yesterday"
    q.quality?.alternatives = "昨天是明确的过去时间"
    XCTAssertThrowsError(try sign(&q, d))
    // Restore a record that an earlier release had accepted.
    let oldSignature = QuestionQuality.digest(q, data: d)
    q.quality?.state = .published
    q.quality?.releasedDigest = oldSignature
    q.quality?.publishedAt = Date()
    q.quality?.reviewer = "乙"
    q.confirmed = true
    d.questions.append(q)
    XCTAssertFalse(
      StudyPlanner.variants(for: d.questions[0], in: d).contains { $0.id == q.id },
      "把实际考时态的题作为‘范围限定’迁移练习")
  }

  func testA04ReplacingAudioPreservesQuestionActuallyHeard() throws {
    var (q, d) = fixture()
    d.questions[0].kind = "听力"
    d.questions[0].audioFile = "root.m4a"
    q.kind = "听力"
    q.audioFile = "recording-one.m4a"
    q.quality?.excerpt = "00:05 club members"
    try sign(&q, d)
    d.questions.append(q)
    let exposure = try XCTUnwrap(
      StudyPlanner.record(
        .init(root: d.questions[0], question: q, fresh: true),
        response: q.answer, hinted: false, guessed: false, manualCorrect: nil, onPaper: false,
        into: &d))
    q.audioFile = "recording-two.m4a"
    q.quality?.excerpt = "00:12 members"
    try sign(&q, d)
    AuthoredQuestionChanges.save(q, in: &d)
    XCTAssertEqual(
      d.questions.first { $0.id == exposure.questionID }?.audioFile, "recording-one.m4a",
      "旧作答查回时关联到第二段录音")
  }

  func testA05ArchiveBundledRevisionPreservesReviewedHistoricalEvidence() throws {
    var (_, d) = fixture()
    let item = try XCTUnwrap(OfflineExercise.all.first { $0.matches(d.questions[0]) })
    var q = item.question(for: d.questions[0])
    let old = try XCTUnwrap(
      StudyPlanner.record(
        .init(root: d.questions[0], question: q, fresh: true),
        response: q.answer, hinted: false, guessed: false, manualCorrect: nil, onPaper: false,
        into: &d))
    XCTAssertTrue(QuestionQuality.countsAsLearningEvidence(old, data: d))
    q.sourceID = d.sources[0].id
    q.prompt += " Select the best answer."
    var r = QuestionQualityRecord()
    r.locator = "教师编题 1"
    r.method = "细读调查范围"
    r.excerpt = q.passage
    for letter in QuestionQuality.choiceNames(q) where letter != q.answer {
      r.distractors[letter] = "不符合样本范围"
    }
    q.quality = r
    try sign(&q, d)
    AuthoredQuestionChanges.save(q, in: &d)
    XCTAssertTrue(
      QuestionQuality.countsAsLearningEvidence(old, data: d),
      "未下架、合法的旧作答在普通增加题干说明后从周报统计消失")
  }

  func testA06BlindReviewMustRetainPublicNumbers() {
    let given = "Town A has 1356789 residents. Town B has 1456789 residents. Which town is larger?"
    let displayed = BlindMaterial(passage: given, prompt: "Compare.", options: [])
    let shown = displayed.local
    XCTAssertFalse(displayed.canSendUnchanged)
    XCTAssertFalse(displayed.remote.contains("1356789"))
    XCTAssertTrue(shown.contains("1356789") && shown.contains("1456789"), "盲答人实际看到 " + shown)
  }

  func testA07IncompleteItemCannotPublishWithoutGap() throws {
    var (q, d) = fixture()
    q.kind = "完形填空"
    q.passage = "The driver stopped in time because the lights turned red."
    q.prompt = "Choose the best word for the blank."
    q.options = ["red", "green", "blue", "pink"]
    q.quality?.excerpt = "the lights turned red"
    q.quality?.distractors = ["B": "不符合上下文", "C": "无依据", "D": "无依据"]
    XCTAssertTrue(QuestionQuality.issues(q, in: d).contains { $0.contains("空位") })
    XCTAssertThrowsError(try sign(&q, d))
    q.passage = "The bus stopped when the lights turned [41]."
    q.quality?.excerpt = "The bus stopped"
    XCTAssertNoThrow(try sign(&q, d))
  }

  func testA08EvidenceMayNotBeAnEmptyGenericInstruction() throws {
    var (q, d) = fixture()
    q.prompt = "Choose the best answer."
    q.quality?.excerpt = q.prompt
    XCTAssertThrowsError(try sign(&q, d), "支持依据仅为答题指令 \(q.prompt)，仍可盲答发布")
  }

  func testA09BroadSkillCannotPublishUnmatchableAuthenticItem() throws {
    var (q, d) = fixture()
    q.kind = "阅读理解"
    q.skill = "阅读理解"
    q.origin = "真题"
    q.parentID = nil
    q.number = "22"
    let unableToTarget = WeaknessAnalysis.skill(of: q) == nil
    if unableToTarget {
      XCTAssertThrowsError(try sign(&q, d), "题卡发布成功且标‘已加入练习’，实际任何错题都不能匹配无细分考点的未做真题")
    }
  }

  func testGenerationFormatPreservesPunctuationAndRequiresTargetGap() {
    let output = AuthoringModel.Draft(
      passage: "The dog wagged its tail when it was 12 years old.",
      prompt: "Choose the best word.", options: ["its", "it's", "his", "your"], answer: "A",
      explanation: "所有关系")
    XCTAssertTrue(GenerationFormat.reading.accepts(output))
    XCTAssertFalse(GenerationFormat.cloze.accepts(output))
    var ready = output
    ready.passage = "The dog wagged ___ tail when it was 12 years old."
    XCTAssertTrue(GenerationFormat.cloze.accepts(ready))
  }
}
