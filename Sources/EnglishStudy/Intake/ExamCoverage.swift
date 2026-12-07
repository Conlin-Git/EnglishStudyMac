import CryptoKit
import Foundation

enum CoverageState: String, CaseIterable {
  case missing = "缺题"
  case conflict = "有冲突"
  case pending = "待核"
  case markedMissingKey = "已标错待补答案"
  case verified = "已核"
}

struct CoverageRow: Identifiable {
  var number: String
  var state: CoverageState
  var reasons: [String]
  var pageIDs: [UUID]
  var questions: [StudyQuestion]
  var expected: Bool
  var fingerprint: String
  var canResolveConflict: Bool
  var canIgnoreFalseDetection: Bool
  var id: String { number }
}

struct CoveragePageIssue: Identifiable {
  var page: PageAsset
  var message: String
  var id: UUID { page.id }
}

struct CoverageCounts {
  var expected = 0
  var unconfiguredExams = 0
  var missing = 0
  var conflict = 0
  var pending = 0
  var verified = 0
  var markedMissingKey = 0
  var unresolvedPages = 0
  var confirmedMistakes = 0
  var attention: Int { missing + conflict + pending + markedMissingKey + unresolvedPages }

  mutating func add(_ other: CoverageCounts) {
    expected += other.expected
    unconfiguredExams += other.unconfiguredExams
    missing += other.missing
    conflict += other.conflict
    pending += other.pending
    verified += other.verified
    markedMissingKey += other.markedMissingKey
    unresolvedPages += other.unresolvedPages
    confirmedMistakes += other.confirmedMistakes
  }
}

struct ExamCoverage {
  var rows: [CoverageRow]
  var pageIssues: [CoveragePageIssue]
  var counts: CoverageCounts

  static func invalidateChangedPages(before: StudyData, after: inout StudyData) {
    let old = Dictionary(uniqueKeysWithValues: before.pages.map { ($0.id, $0) })
    let next = Dictionary(uniqueKeysWithValues: after.pages.map { ($0.id, $0) })
    let changed = Set(
      old.compactMap { id, p -> UUID? in
        guard let n = next[id] else { return id }
        return p.file != n.file || p.index != n.index || p.text != n.text || p.role != n.role
          || p.examID != n.examID || p.state != n.state ? id : nil
      })
    guard !changed.isEmpty else { return }
    // Re-recognizing the stem can reverse its meaning while leaving both answer letters unchanged.
    let changedPapers = changed.filter { id in
      guard let p = old[id], p.role == "试卷" else { return false }
      guard let n = next[id] else { return true }
      return p.file != n.file || p.index != n.index || p.role != n.role || p.examID != n.examID
        || p.text.split(whereSeparator: \.isWhitespace)
          != n.text.split(whereSeparator: \.isWhitespace)
    }
    if !changedPapers.isEmpty {
      for i in after.questions.indices
      where after.questions[i].parentID == nil
        && !changedPapers.isDisjoint(with: after.questions[i].pageIDs)
      {
        after.questions[i].confirmed = false
      }
    }
    for i in after.exams.indices {
      after.exams[i].checkedMaterialPageIDs?.removeAll { changed.contains($0) }
    }
  }

  static func invalidAssessment(_ q: StudyQuestion) -> String? {
    let strip: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard !strip(q.prompt).isEmpty else { return "缺题干，请补齐后再核对。" }
    guard !strip(q.answer).isEmpty else { return "缺参考答案或评分依据。" }
    guard !strip(q.studentAnswer).isEmpty || q.manualWrong != nil else {
      return "学生原答为空，需核实未作答或补录。"
    }
    if ["写作", "作文", "应用文", "续写"].contains(where: q.kind.contains), q.manualWrong == nil {
      return "写作需按评分依据人工判定。"
    }
    if q.kind.contains("阅读"), strip(q.passage).isEmpty,
      q.prompt.range(
        of:
          #"(?i)\b(?:according to (?:the |this )?(?:passage|text|article|paragraph)|(?:this|the) (?:passage|article)|the underlined (?:word|phrase|sentence))\b|根据(?:文章|原文)|划线(?:词|句)"#,
        options: .regularExpression) != nil
    {
      return "这道阅读题引用原文，请补全阅读材料后确认。"
    }
    if !q.options.isEmpty {
      let allowed = Set("ABCDEFG".prefix(q.options.count).map(String.init))
      let accepted = q.answer.precomposedStringWithCompatibilityMapping.components(separatedBy: "|")
        .map { strip($0).uppercased() }
      if !accepted.allSatisfy(allowed.contains) { return "参考选项超出本题选项范围，请核对选项与答案。" }
      let original = strip(q.studentAnswer.precomposedStringWithCompatibilityMapping).uppercased()
      if !original.isEmpty && !allowed.contains(original)
        && (q.manualWrong == nil || (original.count == 1 && original.first?.isLetter == true))
      {
        return "学生所填选项超出本题选项范围，请对照原答。"
      }
    }
    return nil
  }

  static func normalizedNumber(_ input: String) -> String {
    let label = input.precomposedStringWithCompatibilityMapping.trimmingCharacters(
      in: .whitespacesAndNewlines)
    if let n = Int(label), n >= 0 { return String(n) }
    if label.hasPrefix("第"), label.hasSuffix("题") {
      let inner = label.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
      if let n = Int(inner), n >= 0 { return String(n) }
      if inner.range(of: #"^[0-9]{1,3}\([0-9]{1,2}\)$"#, options: .regularExpression) != nil {
        return inner
      }
    }
    return label
  }

  /// Supports explicit non-contiguous sets and labels such as 56(1)、应用文、读后续写.
  static func expectedNumbers(_ text: String) throws -> [String] {
    var result: [String] = []
    var seen = Set<String>()
    let cleaned = text.precomposedStringWithCompatibilityMapping
    let numericRange = #"^[0-9]+\s*[-~–—至]\s*[0-9]+$"#
    let numericToken = #"^[0-9]+(?:[-~–—至][0-9]+)?$"#
    let groups = cleaned.components(separatedBy: CharacterSet(charactersIn: ",，、;；\n"))
    for group in groups {
      let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
      let tokens =
        words.allSatisfy { $0.range(of: numericToken, options: .regularExpression) != nil }
        ? words : [trimmed]
      for token in tokens {
        var items = [normalizedNumber(token)]
        if token.range(of: numericRange, options: .regularExpression) != nil {
          let parts = token.components(separatedBy: CharacterSet(charactersIn: "-~–—至")).map {
            $0.trimmingCharacters(in: .whitespaces)
          }
          guard parts.count == 2, let lower = Int(parts[0]), let upper = Int(parts[1]), lower >= 1,
            upper <= 999, upper >= lower
          else {
            throw IntakeFailure.message("题号范围“\(token)”无效，请按从小到大填写 1 至 999。")
          }
          items = (lower...upper).map(String.init)
        } else if token.range(of: #"^[0-9]+[-~–—至]|^[-~–—至][0-9]+$"#, options: .regularExpression)
          != nil
        {
          throw IntakeFailure.message("题号范围“\(token)”不完整。")
        } else if token.count > 48 || items[0].isEmpty
          || Int(items[0]).map({ !(1...999).contains($0) }) == true
        {
          throw IntakeFailure.message("题号“\(token)”无效。")
        }
        for value in items where seen.insert(value).inserted { result.append(value) }
        guard result.count <= 1200 else { throw IntakeFailure.message("一场考试最多支持 1200 个编号。") }
      }
    }
    return result
  }

  static func summary(in data: StudyData, includeDemo: Bool = false) -> CoverageCounts {
    data.exams.filter { includeDemo || !$0.isDemo }.reduce(into: CoverageCounts()) { total, exam in
      total.add(report(exam: exam, in: data).counts)
    }
  }

  private static func pageIdentity(_ p: PageAsset) -> String {
    [p.id.uuidString, p.role, p.file, String(p.index), p.state].joined(separator: "/")
  }
  static func report(exam: Exam, in data: StudyData) -> ExamCoverage {
    if exam.score?.absent == true
      && !data.questions.contains(where: {
        $0.examID == exam.id && ExamScore.hasOriginalResponse($0)
      })
    {
      return ExamCoverage(rows: [], pageIssues: [], counts: CoverageCounts())
    }
    var expectedSet = Set<String>()
    let expected = (exam.expectedNumbers ?? []).map(normalizedNumber).filter { expectedSet.insert($0).inserted }
    let pages = data.pages.filter { $0.examID == exam.id && $0.role != "听力" }
      .sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
    let records = data.questions.filter {
      $0.examID == exam.id && $0.parentID == nil && ($0.origin == "试卷" || $0.origin == "真题")
    }
    let byNumber = Dictionary(grouping: records, by: { normalizedNumber($0.number) })
    let manualPages = Set(exam.checkedMaterialPageIDs ?? [])
    var paper: [String: [(PageAsset, IntakeCandidate)]] = [:]
    var answers: [String: [(PageAsset, Set<String>)]] = [:]
    var pageIssues: [CoveragePageIssue] = []
    for page in pages {
      let keys: Set<String>
      if page.role == "试卷" {
        let candidates = IntakeReader.candidates(page.text)
        keys = Set(candidates.map(\.number))
        for c in candidates { paper[c.number, default: []].append((page, c)) }
      } else {
        let evidence = IntakeReader.evidence(on: page)
        keys = Set(evidence.keys)
        for (n, v) in evidence { answers[n, default: []].append((page, v)) }
      }
      if !manualPages.contains(page.id),
        keys.isEmpty || page.state.hasPrefix("失败") || page.state.contains("低置信")
      {
        let why =
          page.state == "待识别" || page.state.hasPrefix("失败") || page.state.contains("低置信")
          ? page.state : (page.role == "试卷" ? "未提取到小题题号" : "未提取到可编号的答案")
        pageIssues.append(CoveragePageIssue(page: page, message: why))
      }
    }
    let inferred = Set(byNumber.keys).union(paper.keys).union(answers.keys)
    let extras = inferred.subtracting(expectedSet).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
    var rows: [CoverageRow] = []
    func recordFingerprint(_ q: StudyQuestion) -> String {
      // Length-prefix variable fields so punctuation inside a question cannot merge two records.
      let fields =
        [
          q.id.uuidString, q.kind, q.passage, q.prompt, q.answer, q.studentAnswer,
          String(describing: q.manualWrong),
        ] + q.options
      return fields.map { String($0.utf8.count) + ":" + $0 }.joined()
    }
    var counts = CoverageCounts()
    counts.expected = expectedSet.count
    counts.unconfiguredExams = expected.isEmpty ? 1 : 0
    counts.unresolvedPages = pageIssues.count
    for number in expected + extras {
      let questions = byNumber[number] ?? []
      let hits = paper[number] ?? []
      let refs = answers[number] ?? []
      let isExpected = expectedSet.contains(number)
      let outside = !expected.isEmpty && !isExpected
      let evidence =
        hits.map { pageIdentity($0.0) + "=" + $0.1.body + $0.1.options.joined(separator: "|") }
        + refs.map { pageIdentity($0.0) + "=" + $0.1.sorted().joined() }
        + questions.map(recordFingerprint)
      let hash = SHA256.hash(
        data: Data(([number] + evidence.sorted()).joined(separator: "\n").utf8)
      ).map { String(format: "%02x", $0) }.joined()
      let resolved = exam.coverageDecisions?[number] == hash
      if resolved && !isExpected && questions.isEmpty { continue }
      var reasons: [String] = []
      if questions.count > 1 { reasons.append("题库里有 \(questions.count) 条同号记录，需逐一核对题号。") }
      if hits.count > 1 { reasons.append("试卷中出现 \(hits.count) 处同号题干，需确认对应原页。") }
      if outside { reasons.append("此编号在应有题号清单之外，请核实卷别和编号。") }
      for role in ["答题卡", "参考答案"] {
        let group = refs.filter { $0.0.role == role }
        if group.count == 1, let values = group.first?.1, values.count == 1,
          let evidence = values.first, evidence != "?", let record = questions.first
        {
          let value = role == "答题卡" ? record.studentAnswer : record.answer
          if !value.isEmpty && !matchesStudyAnswer(evidence, value) {
            reasons.append("\(role)识别为 \(evidence)，与题库记录不同。")
          }
        }
        if group.count > 1 || group.contains(where: { $0.1.count > 1 || $0.1.contains("?") }) {
          reasons.append("\(role)有重复、空涂、多涂或冲突的记录。")
        }
      }
      var state: CoverageState
      let hasUnresolvedConflict = !reasons.isEmpty && (!resolved || questions.count > 1 || outside)
      if hasUnresolvedConflict {
        state = .conflict
        if questions.contains(where: {
          $0.manualWrong == true
            && $0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
          reasons.append("此题已人工标错，仍缺参考答案。")
        }
      } else if questions.isEmpty {
        state = .missing
        reasons = [hits.isEmpty ? "尚无题干记录，请核对原页并补题。" : "原页里有题干，尚未建题。"]
      } else if let q = questions.first {
        if q.manualWrong == true && q.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          state = .markedMissingKey
          reasons = ["已人工标错，补齐参考答案后可进入巩固练习。"]
        } else if let why = invalidAssessment(q) {
          state = .pending
          reasons = [why]
        } else if !q.confirmed {
          state = .pending
          reasons = ["请核对题干、学生原答和参考答案。"]
        } else {
          state = .verified
          reasons = [q.isMistake ? "已核对 · 错题" : "已核对"]
          if q.isMistake { counts.confirmedMistakes += 1 }
        }
      } else {
        continue
      }
      let pageIDs = Set(hits.map { $0.0.id } + refs.map { $0.0.id } + questions.flatMap(\.pageIDs))
      let sortedIDs = pages.filter { pageIDs.contains($0.id) }.map(\.id)
      rows.append(
        CoverageRow(
          number: number, state: state, reasons: reasons, pageIDs: sortedIDs, questions: questions,
          expected: isExpected, fingerprint: hash,
          canResolveConflict: state == .conflict && !outside && questions.count == 1
            && questions[0].confirmed && invalidAssessment(questions[0]) == nil,
          canIgnoreFalseDetection: !isExpected && questions.isEmpty))
      switch state {
      case .missing: counts.missing += 1
      case .conflict: counts.conflict += 1
      case .pending: counts.pending += 1
      case .markedMissingKey: counts.markedMissingKey += 1
      case .verified: counts.verified += 1
      }
    }
    return ExamCoverage(rows: rows, pageIssues: pageIssues, counts: counts)
  }
}
