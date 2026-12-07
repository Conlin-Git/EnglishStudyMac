import Foundation

enum IntakeDrafts {
  /// The batch operation never confirms answers. Ambiguous numbering is left for manual entry.
  static func collect(exam: Exam, pages: [PageAsset], existing: [StudyQuestion]) -> [StudyQuestion]
  {
    let pages = pages.filter { $0.examID == exam.id }
    let candidates = pages.filter { $0.role == "试卷" }.flatMap { page in
      IntakeReader.candidates(page.text).map { (page, $0) }
    }
    let occurrences = Dictionary(grouping: candidates, by: { $0.1.number })
    let existingNumbers = Set(
      existing.filter { $0.examID == exam.id && $0.parentID == nil }.map {
        ExamCoverage.normalizedNumber($0.number)
      })
    let answerPages = pages.filter { $0.role == "答题卡" || $0.role == "参考答案" }.map {
      ($0, IntakeReader.evidence(on: $0))
    }
    var result: [StudyQuestion] = []
    for (page, candidate) in candidates {
      guard !existingNumbers.contains(candidate.number), occurrences[candidate.number]?.count == 1
      else { continue }
      var q = StudyQuestion(
        examID: exam.id, number: candidate.number, kind: candidate.kind ?? "阅读理解",
        passage: candidate.passage, prompt: candidate.body,
        options: candidate.options, pageIDs: [page.id])
      for role in ["答题卡", "参考答案"] {
        let matches = answerPages.compactMap { item -> (PageAsset, Set<String>)? in
          guard item.0.role == role, let a = item.1[candidate.number] else { return nil }
          return (item.0, a)
        }
        guard matches.count == 1, let (p, values) = matches.first, values.count == 1,
          let answer = values.first, answer != "?"
        else { continue }
        if role == "答题卡" { q.studentAnswer = answer } else { q.answer = answer }
        q.pageIDs.append(p.id)
      }
      // These tags remain draft suggestions until the user confirms the record.
      if let proposal = IntakeDiagnosis.suggest(for: q) { q.skill = proposal.skill }
      result.append(q)
    }
    return result
  }
}
