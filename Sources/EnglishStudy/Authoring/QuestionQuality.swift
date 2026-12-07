import CryptoKit
import Foundation

enum QualityState: String, Codable { case draft, published, returned, withdrawn }

struct QualityBlindReview: Codable, Equatable {
  var answer: String
  var reasoning: String
  var solver: String
  var digest: String
}

struct QuestionQualityRecord: Codable, Equatable {
  var state = QualityState.draft
  var locator = ""
  var method = ""
  var excerpt = ""
  var alternatives = ""
  var distractors: [String: String] = [:]
  var blind: QualityBlindReview?
  var reviewer = ""
  var publishedAt: Date?
  var releasedDigest: String?
  var disputedThrough: Date?
  var issue = ""
}

enum QuestionQuality {
  static func needsReview(_ q: StudyQuestion) -> Bool {
    q.quality != nil || q.origin == "原创"
      || (q.origin == "真题" && q.parentID == nil && q.examID == nil && q.studentAnswer.isEmpty)
  }
  static func writing(_ q: StudyQuestion) -> Bool {
    ["写作", "续写", "应用文", "作文"].contains(where: { q.kind.contains($0) })
  }
  static func listening(_ q: StudyQuestion) -> Bool { q.kind.contains("听力") }
  private static func missing(_ s: String) -> Bool { AuthoringText.normalized(s).isEmpty }
  private static func prose(_ s: String) -> String {
    s.precomposedStringWithCompatibilityMapping.lowercased().split(whereSeparator: {
      $0.isWhitespace
    }).joined(separator: " ")
  }
  private static func flagged(_ fields: String, _ pattern: String) -> Bool {
    fields.range(of: pattern, options: .regularExpression) != nil
  }
  static func choiceNames(_ q: StudyQuestion) -> [String] {
    "ABCDEFG".prefix(q.options.count).map(String.init)
  }
  private static func isGap(_ q: StudyQuestion) -> Bool {
    q.options.isEmpty && !writing(q) && !listening(q)
  }
  private static func targetIssues(_ q: StudyQuestion, data: StudyData) -> [String] {
    if WeaknessAnalysis.skill(of: q) == nil { return ["填写可用于同考点练习的具体考点，如“范围限定”。"] }
    if q.origin == "原创",
      let root = data.questions.first(where: { $0.id == q.parentID }),
      !StudyPlanner.aligned(q, with: root) {
      return ["巩固题与关联原题的考点或听写方式不匹配，请核对所选错题及训练目标。"]
    }
    return []
  }

  static func hasMarkedGap(passage: String, prompt: String) -> Bool {
    let markers = #"_{2,}|…|\.{3,}|[\[（(【〔]\s*(?:\d{1,3}|[a-g]|blank|空|\s*)\s*[\]）)】〕]"#
    return flagged(prose(passage + " " + prompt), markers)
  }

  private static func materialIssues(_ q: StudyQuestion, excerpt: String) -> [String] {
    var result: [String] = []
    let passage = prose(q.passage)
    if (q.kind.contains("完形") || q.kind.contains("七选") || q.kind.contains("语法填空"))
      && !hasMarkedGap(passage: q.passage, prompt: q.prompt) {
      result.append("材料中需要可定位的作答空位，例如 ___ 或 [41]。")
    }
    if !excerpt.isEmpty && !isGap(q) && !writing(q) && !listening(q) {
      let reading = ["阅读", "完形", "七选", "衔接"].contains(where: q.kind.contains)
      let context = reading ? passage : prose(q.passage + " " + q.prompt)
      if !context.contains(prose(excerpt)) {
        result.append(reading ? "证据引文须可在阅读材料中逐字定位。" : "证据引文须可在当前材料或题干中逐字定位。")
      }
    }
    return result
  }

  static func issues(_ q: StudyQuestion, in data: StudyData, checkDuplicates: Bool = true)
    -> [String]
  {
    let r = q.quality ?? QuestionQualityRecord()
    var issues: [String] = []
    if missing(q.prompt) || missing(q.answer) { issues.append("补全可读的题干和参考答案。") }
    issues += targetIssues(q, data: data)
    if missing(q.explanation) { issues.append("写明为什么参考答案成立。") }
    if missing(r.locator) || missing(r.method) { issues.append("记录出处、篇名题号及这道题具体怎么考。") }
    let source = data.sources.first(where: { $0.id == q.sourceID })
    if q.sourceID != nil && source == nil { issues.append("关联的来源已缺失，请重新选择。") }
    if q.origin == "真题" && (source == nil || missing(q.number)) {
      issues.append("真题须有来源卡，以及与原卷勘对的篇名或题号。")
    }
    if let source,
      source.file == nil
        && !(URL(string: source.url).map {
          ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil
        } ?? false)
    {
      issues.append("来源卡需要可核查的网页地址或本地附件。")
    }
    if q.origin == "原创" && !data.questions.contains(where: { $0.id == q.parentID && $0.isMistake })
    {
      issues.append("需关联一条已确认、仍需巩固的原错题。")
    }
    let studentSide = ([q.passage, q.prompt] + q.options).joined(separator: "\n")
    if flagged(
      studentSide,
      #"(?im)(?:正确答案|参考答案|答案|answer\s*key|correct\s*(?:answer|option))\s*(?:是|为|is|[:：=])\s*[A-Za-z\p{Han}0-9]|(?:^|\b)answer\s*[:：=]\s*[a-z0-9]|[✅✔✓☑]|(?:^|\s)\[correct\]"#
    ) {
      issues.append("题面或选项带有答案标记，请移至解析区。")
    }
    if q.passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !listening(q)
      && !writing(q) && !isGap(q)
    {
      issues.append("补全阅读、衔接或完形题依赖的原材料。")
    }
    if listening(q) && (q.audioFile ?? "").isEmpty { issues.append("听力题须关联已核对的实际音频。") }
    if missing(r.excerpt) { issues.append(listening(q) ? "记录音频时间点与原话。" : "记录原文证据句、语法依据或写作评分依据。") }
    issues += materialIssues(q, excerpt: r.excerpt)
    if !q.options.isEmpty {
      let letters = choiceNames(q)
      let answer = AuthoringText.clean(q.answer).uppercased()
      if !(2...7).contains(q.options.count) || !letters.contains(answer) {
        issues.append("核对选项数量和答案字母是否匹配。")
      }
      if q.options.contains(where: missing)
        || Set(q.options.map(AuthoringText.optionKey)).count != q.options.count
      {
        issues.append("删除重复选项并补全空选项。")
      }
      if q.kind.contains("七选五") && q.options.count != 7 { issues.append("七选五应保留完整的七个备选句。") }
      if q.kind.contains("语法填空") { issues.append("语法填空应保留空格与必要提示词，并在答案栏登记可接受写法。") }
      if q.options.contains(where: { flagged($0, #"^\s*[A-G][.．、)]\s+"#) }) {
        issues.append("选项文本含有字母编号，需对照原卷核对顺序后移除编号。")
      }
      let missingReasons = letters.filter { $0 != answer && missing(r.distractors[$0] ?? "") }
      if !missingReasons.isEmpty {
        issues.append("说明干扰项 " + missingReasons.joined(separator: "、") + " 各错在哪里。")
      }
    } else if ["阅读", "完形", "七选", "衔接"].contains(where: q.kind.contains) {
      issues.append("该题型缺少选项。")
    }
    if isGap(q) {
      let parts = q.answer.components(separatedBy: "|").map(AuthoringText.clean)
      if parts.contains(where: missing) || Set(parts.map(prose)).count != parts.count
        || q.answer.contains("/") || q.answer.contains("／")
      {
        issues.append("用 | 分隔全部可接受的等价答案，删除空值和重复值。")
      }
      if missing(r.alternatives) { issues.append("说明语法、时态或搭配怎样排除其他填法；等价写法请全部列入答案。") }
      let context = prose(q.prompt + " " + q.passage)
      if parts.count == 1 && !context.contains("would ")
        && !["动名词", "不定式", "gerund", "infinitive", "-ing form"].contains(where: context.contains)
        && flagged(context, #"\b(?:likes?|loves?|starts?|begins?|continues?)\s+_{2,}\s*\([a-z]+\)"#)
      {
        issues.append("此结构常兼容不定式和动名词；请补充限定条件或列出两种可接受答案。")
      }
    }
    if checkDuplicates {
      let others = data.questions.filter { $0.authorReview != "旧版 · 保留既往作答" && $0.id != q.id }
      let exact = others.contains {
        AuthoringText.normalized($0.passage + $0.prompt)
          == AuthoringText.normalized(q.passage + q.prompt)
      }
      if exact || (q.origin == "原创" && AuthoringText.duplicate(q, among: others)) {
        issues.append("题面与题库或原错题重复，请核对题源或更换材料。")
      }
    }
    return issues
  }

  /// An editorial approval is bound to the student-visible content and supporting evidence.
  static func digest(_ q: StudyQuestion, data: StudyData) -> String {
    let r = q.quality ?? QuestionQualityRecord()
    let s = data.sources.first(where: { $0.id == q.sourceID })
    let parent = data.questions.first(where: { $0.id == q.parentID })
    let parts =
      [
        q.origin, q.number, q.kind, q.passage, q.prompt, q.answer, q.explanation, q.skill, q.cause,
        q.sourceID?.uuidString ?? "", q.parentID?.uuidString ?? "", q.audioFile ?? "",
        r.locator, r.method, r.excerpt, r.alternatives, s?.title ?? "", s?.year ?? "", s?.url ?? "",
        s?.file ?? "", s?.notes ?? "",
        parent?.prompt ?? "", parent?.skill ?? "", parent?.answer ?? "",
      ] + q.options
      + choiceNames(q).map { r.distractors[$0] ?? "" }
    let bytes = (try? JSONEncoder().encode(parts)) ?? Data()
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }

  static func publish(
    _ q: inout StudyQuestion, reviewer: String, data: StudyData, at date: Date = Date()
  ) throws {
    let failures = issues(q, in: data)
    guard failures.isEmpty else { throw AuthoringFailure(failures.joined(separator: "\n")) }
    let signature = digest(q, data: data)
    guard var r = q.quality, let blind = r.blind, blind.digest == signature,
      !missing(blind.reasoning), !missing(blind.solver),
      writing(q) ? !missing(blind.answer) : q.accepts(blind.answer)
    else {
      throw AuthoringFailure("请对当前版本独立盲答，解决分歧后再复核。")
    }
    guard !missing(reviewer) else { throw AuthoringFailure("请填写复核人称呼以便回查。") }
    if prose(reviewer) == prose(blind.solver) { throw AuthoringFailure("请让另一位复核人检查本题，或使用独立的模型盲答。") }
    r.state = .published
    r.publishedAt = date
    r.reviewer = AuthoringText.clean(reviewer)
    r.releasedDigest = signature
    r.issue = ""
    q.quality = r
    q.confirmed = true
    q.blindAnswer = blind.solver + " · " + blind.answer + " · " + blind.reasoning
    q.authorReview = "已人工复核 · " + r.reviewer
    q.correctedAt = date
    q.revisions.append(date.formatted() + " · " + q.authorReview!)
  }

  static func withdraw(_ q: inout StudyQuestion, reason: String, at date: Date = Date()) throws {
    guard !missing(reason) else { throw AuthoringFailure("请记录退回或下架原因。") }
    var r = q.quality ?? QuestionQualityRecord()
    let released = q.confirmed || r.publishedAt != nil || r.state == .withdrawn
    r.state = released ? .withdrawn : .returned
    r.issue = AuthoringText.clean(reason)
    if released { r.disputedThrough = date }
    r.blind = nil
    r.releasedDigest = nil
    q.quality = r
    q.confirmed = false
    q.blindAnswer = nil
    q.authorReview = (released ? "争议下架 · " : "已退回 · ") + r.issue
    q.revisions.append(date.formatted() + " · " + q.authorReview!)
  }

  private static func canonical(_ q: StudyQuestion, data: StudyData) -> Bool {
    guard q.quality == nil,
      let parent = data.questions.first(where: { $0.id == q.parentID }),
      let item = OfflineExercise.all.first(where: { "offline." + $0.key == q.materialID })
    else { return false }
    let original = item.question(for: parent)
    return original.id == q.id && original.origin == q.origin && original.kind == q.kind
      && original.skill == q.skill
      && original.passage == q.passage && original.prompt == q.prompt
      && original.options == q.options && original.answer == q.answer
      && original.explanation == q.explanation && original.sourceID == q.sourceID
  }
  private static func hasCurrentReview(_ q: StudyQuestion, data: StudyData) -> Bool {
    guard let r = q.quality, r.state == .published, let blind = r.blind,
      r.publishedAt != nil, let signature = r.releasedDigest, !missing(r.reviewer),
      !missing(blind.solver),
      !missing(blind.reasoning), !missing(blind.answer),
      writing(q) || q.accepts(blind.answer)
    else { return false }
    return blind.digest == signature && signature == digest(q, data: data)
  }
  static func archivedEvidenceIsValid(_ q: StudyQuestion, data: StudyData) -> Bool {
    guard q.authorReview == "旧版 · 保留既往作答" else { return false }
    if q.quality != nil { return hasCurrentReview(q, data: data) }
    guard !data.questions.contains(where: {
      $0.materialID == q.materialID && $0.quality?.disputedThrough != nil
    }) else { return false }
    return canonical(q, data: data)
  }

  static func eligible(_ q: StudyQuestion, data: StudyData) -> Bool {
    guard q.confirmed, !missing(q.prompt), !missing(q.answer), q.authorRequest == nil else {
      return false
    }
    if let stored = data.questions.first(where: { $0.id == q.id }), stored != q {
      guard stored.prompt == q.prompt, stored.passage == q.passage,
        stored.options == q.options, stored.answer == q.answer
      else { return false }
      return eligible(stored, data: data)
    }
    if !needsReview(q) { return true }
    if let quality = q.quality {
      return hasCurrentReview(q, data: data) && targetIssues(q, data: data).isEmpty
        && materialIssues(q, excerpt: quality.excerpt).isEmpty
    }
    if q.materialID.hasPrefix("offline."),
      data.questions.contains(where: {
        $0.materialID == q.materialID && $0.quality?.disputedThrough != nil
      })
    {
      return false
    }
    return canonical(q, data: data)
  }
  static func label(_ q: StudyQuestion, data: StudyData) -> String {
    if q.quality?.state == .withdrawn { return "争议下架" }
    if q.quality?.state == .returned { return "已退回" }
    return eligible(q, data: data) ? "已加入练习" : "待审核"
  }
  static func countsAsLearningEvidence(_ a: Attempt, data: StudyData) -> Bool {
    guard let q = data.questions.first(where: { $0.id == a.questionID }) else { return false }
    if a.isTransfer {
      guard let root = data.questions.first(where: { $0.id == a.parentID }),
        StudyPlanner.aligned(q, with: root) else { return false }
    }
    return assessableVersion(a, question:q, data:data)
  }

  // A first exposure and a valid observation of the targeted skill are separate questions.
  static func assessableVersion(_ a: Attempt, question q: StudyQuestion, data: StudyData) -> Bool {
    if let cutoff = q.quality?.disputedThrough, a.date <= cutoff { return false }
    if q.authorReview == "旧版 · 保留既往作答" { return archivedEvidenceIsValid(q, data: data) }
    return eligible(q, data: data)
  }
}
