import Foundation

enum ScoreCategory: String, CaseIterable, Codable, Identifiable {
  case listening = "听力"
  case reading = "阅读理解"
  case gap = "七选五"
  case cloze = "完形填空"
  case grammar = "语法填空"
  case practical = "应用文写作"
  case continuation = "读后续写"
  case allReading = "阅读合计"
  case allWriting = "写作合计"
  case other = "其他"
  var id: Self { self }
  var label: String {
    switch self {
    case .reading: return "阅读理解（不含七选五）"
    case .allReading: return "阅读合计（阅读理解及七选五）"
    case .allWriting: return "写作合计（应用文及续写）"
    default: return rawValue
    }
  }
  var questionKinds: Set<String> {
    switch self {
    case .allReading: return [Self.reading.rawValue, Self.gap.rawValue]
    case .allWriting: return [Self.practical.rawValue, Self.continuation.rawValue]
    case .other: return []
    default: return [rawValue]
    }
  }
  func overlaps(_ other: Self) -> Bool {
    self == other || !questionKinds.isDisjoint(with: other.questionKinds)
  }
}

struct ScoreLine: Codable, Equatable, Identifiable {
  var category: ScoreCategory
  var earned: Decimal
  var maximum: Decimal
  var id: ScoreCategory { category }
  var lost: Decimal { maximum - earned }
}

/// A starting point for discussing one marked paper, using points in that paper's own scale.
enum PaperReview {
  case absent
  case needsSections
  case noKnownLoss
  case section(ScoreLine, tied: [ScoreCategory], example: StudyQuestion?)

  static func firstStep(for exam: Exam, in learningData: StudyData) -> Self {
    guard let score = exam.score else { return .needsSections }
    if score.absent { return .absent }
    guard !score.lines.isEmpty else { return .needsSections }
    guard let largest = score.lines.map(\.lost).max(), largest > 0 else { return .noKnownLoss }
    let candidates = score.lines.filter { $0.lost == largest }
    // Prefer a tied section with an actual paper response to discuss. Preserve entry order otherwise.
    for line in candidates {
      if let example = ExamScore.related(line, examID: exam.id, learningData: learningData).first {
        return .section(line, tied: candidates.map(\.category), example: example)
      }
    }
    return .section(candidates[0], tied: candidates.map(\.category), example: nil)
  }
}

extension ScoreCategory {
  func reviewAction(for question: StudyQuestion) -> String {
    // For a combined mark, use the type of the selected original when choosing the next action.
    switch ScoreCategory(rawValue: question.kind) ?? self {
    case .listening:
      if question.audioFile == nil { return "请先为这道题补上对应原音，再回听并记下决定答案的那句话。" }
      return "回听原音，指出决定答案的那句话，再对照你当时听到的词。"
    case .reading, .allReading:
      return "从原文划出依据，再指出你选的那一项多说、漏说或改动了什么。"
    case .gap:
      return "把答案放回空格，分别指出它与前一句、后一句的联系。"
    case .cloze:
      return "遮住选项，读空格前后两句，说出语境需要的意思，再解释原选词哪里不合适。"
    case .grammar:
      return "圈出句中谓语，说明空格所需的成分，再核对原答的词形。"
    case .practical:
      return "对照任务要求和老师批注，重写一句遗漏要点或语气不合适的话。"
    case .continuation:
      return "从原文找一处人物动机或情节线索，按老师批注改写对应的续写句。"
    case .allWriting, .other:
      return "对照老师批注找出一处扣分依据，写出修改后的答案。"
    }
  }
}

struct ExamScore: Codable, Equatable {
  var absent: Bool
  var earned: Decimal?
  var maximum: Decimal?
  var lines: [ScoreLine]
  var source: String
  var sourcePageID: UUID?

  static func number(_ amount: Decimal) -> String { NSDecimalNumber(decimal: amount).stringValue }

  /// Raw, human-confirmed exam responses. A wrong answer key can invalidate grading,
  /// but leaves evidence that the student attended this exam.
  static func hasOriginalResponse(_ q: StudyQuestion) -> Bool {
    q.parentID == nil && (q.origin == "试卷" || q.origin == "真题") && q.confirmed
      && (q.manualWrong != nil
        || !q.studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  static func absenceConflicts(in data: StudyData) -> [UUID: Set<UUID>] {
    let absent = Set(data.exams.filter { $0.score?.absent == true }.map(\.id))
    guard !absent.isEmpty else { return [:] }
    var conflicts = [UUID: Set<UUID>]()
    for q in data.questions where hasOriginalResponse(q) {
      if let examID = q.examID, absent.contains(examID) {
        conflicts[examID, default: []].insert(q.id)
      }
    }
    return conflicts
  }

  static func checkAttendanceChange(from previous: StudyData, to next: StudyData) throws {
    let current = absenceConflicts(in: next)
    guard !current.isEmpty else { return }
    let prior = absenceConflicts(in: previous)
    for exam in next.exams {
      guard let affected = current[exam.id], !affected.isSubset(of: prior[exam.id] ?? []),
        let added = next.questions.first(where: {
          affected.contains($0.id) && prior[exam.id]?.contains($0.id) != true
        })
      else { continue }
      let number = added.number.isEmpty ? "有题目" : "第 " + added.number + " 题"
      throw StudyError.message(
        "「" + exam.name + "」标记缺考，但" + number
          + "已有核实的原答或人工评价。请先查原卷：实际参加可在成绩页清除缺考或补录成绩；确属缺考则先更正对应题目的原答。")
    }
  }

  static func related(_ line: ScoreLine, examID: UUID, learningData: StudyData) -> [StudyQuestion] {
    learningData.questions.filter {
      $0.examID == examID && $0.isMistake && line.category.questionKinds.contains($0.kind)
    }.sorted { a, b in a.number.localizedStandardCompare(b.number) == .orderedAscending }
  }

  static func previousLine(_ line: ScoreLine, for exam: Exam, in exams: [Exam]) -> (
    Exam, ScoreLine
  )? {
    for earlier in earlierExams(than: exam, in: exams) {
      guard let score = earlier.score, !score.absent,
        let row = score.lines.first(where: {
          $0.category == line.category && $0.maximum == line.maximum
        })
      else { continue }
      return (earlier, row)
    }
    return nil
  }

  private static func earlierExams(than exam: Exam, in exams: [Exam]) -> [Exam] {
    let calendar = Calendar.current
    return exams.filter { other in
      other.isDemo == exam.isDemo && other.id != exam.id
        && calendar.compare(other.date, to: exam.date, toGranularity: .day) == .orderedAscending
    }.sorted { lhs, rhs in
      lhs.date == rhs.date ? lhs.id.uuidString < rhs.id.uuidString : lhs.date > rhs.date
    }
  }

  static func comparable(to exam: Exam, in exams: [Exam]) -> [Exam] {
    guard let record = exam.score, !record.absent, record.earned != nil,
      let maximum = record.maximum
    else { return [] }
    let previous = earlierExams(than: exam, in: exams).filter {
      $0.score?.absent == false && $0.score?.maximum == maximum && $0.score?.earned != nil
    }
    return [exam] + previous.prefix(2)
  }
}

struct ScoreLineInput: Identifiable {
  let id = UUID()
  var category: ScoreCategory
  var earned = ""
  var maximum = ""
}

struct ScoreInput {
  enum Status: String, CaseIterable {
    case attended = "有卷面记录"
    case absent = "缺考"
  }
  var status: Status
  var earned: String
  var maximum: String
  var source: String
  var sourcePageID: UUID?
  var lines: [ScoreLineInput]

  init(_ score: ExamScore?) {
    status = score?.absent == true ? .absent : .attended
    earned = score?.earned.map(ExamScore.number) ?? ""
    maximum = score?.maximum.map(ExamScore.number) ?? ""
    source = score?.source ?? ""
    sourcePageID = score?.sourcePageID
    lines =
      score?.lines.map {
        .init(
          category: $0.category, earned: ExamScore.number($0.earned),
          maximum: ExamScore.number($0.maximum))
      } ?? []
  }

  func validated() throws -> ExamScore {
    let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
    guard sourcePageID != nil || !source.isEmpty else {
      throw StudyError.message("请选择本卷原页或填写可回查的成绩出处。")
    }
    if status == .absent {
      return ExamScore(absent: true, lines: [], source: source, sourcePageID: sourcePageID)
    }
    let total = try Self.parse(earned, "卷面实得")
    let possible = try Self.parse(maximum, "卷面满分")
    if let possible, possible <= 0 { throw StudyError.message("卷面满分须大于零。") }
    if let total {
      guard let possible, total <= possible else { throw StudyError.message("请填写卷面满分，且实得分须在满分以内。") }
    }
    let parts = try lines.map { line -> ScoreLine in
      guard let e = try Self.parse(line.earned, line.category.rawValue + "实得"),
        let m = try Self.parse(line.maximum, line.category.rawValue + "满分"), m > 0, e <= m
      else { throw StudyError.message("请核对「" + line.category.rawValue + "」的实得和满分。") }
      return ScoreLine(category: line.category, earned: e, maximum: m)
    }
    guard total != nil || !parts.isEmpty else { throw StudyError.message("至少填写卷面总成绩或一个完整分项。") }
    for (index, row) in parts.enumerated()
    where parts.prefix(index).contains(where: { row.category.overlaps($0.category) }) {
      throw StudyError.message("「" + row.category.rawValue + "」与已有分项重复或重叠。")
    }
    if let possible {
      let partMax = parts.reduce(Decimal.zero) { $0 + $1.maximum }
      let partEarned = parts.reduce(Decimal.zero) { $0 + $1.earned }
      guard partMax <= possible else { throw StudyError.message("已填分项满分之和超过卷面满分。") }
      if let total, partEarned > total || partMax - partEarned > possible - total {
        throw StudyError.message("分项与总分无法相符，请核对实得分、满分和重复计算的项目。")
      }
    }
    return ExamScore(
      absent: false, earned: total, maximum: possible, lines: parts, source: source,
      sourcePageID: sourcePageID)
  }

  private static func parse(_ text: String, _ field: String) throws -> Decimal? {
    let trimmed = text.precomposedStringWithCompatibilityMapping.trimmingCharacters(
      in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    guard trimmed.range(of: #"^[0-9]{1,5}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
      let value = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX"))
    else {
      throw StudyError.message(field + "需要非负数字，最多两位小数。")
    }
    return value
  }
}
