import Foundation

struct ShortPractice {
  let items: [PlannedExercise]
  let skill: String?
  let evidence: SkillEvidence?
  let source: String
}

enum StudentStart {
  case practice(ShortPractice)
  case checkPapers
  case doneForToday
  case awaiting(Date)
  case needsMaterial(StudyQuestion)
  case absentOnly
  case noMistakes
  case maintained

  static func assess(_ data: StudyData, coverage: CoverageCounts, now: Date = Date()) -> Self {
    let duePlan = StudyPlanner.makePlan(data, now: now)
    if let first = duePlan.first {
      let skill = WeaknessAnalysis.skill(of: first.root)
      let items = duePlan.filter {
        if let skill { return WeaknessAnalysis.skill(of: $0.root) == skill }
        return $0.root.id == first.root.id
      }
      let evidence = skill.flatMap { name in WeaknessAnalysis.profile(data).first { $0.id == name }
      }
      let paper = data.exams.first { $0.id == first.root.examID }?.name ?? "已核原卷"
      return .practice(
        .init(
          items: Array(items.prefix(2)), skill: skill, evidence: evidence,
          source: paper + " · 第 " + first.root.number + " 题"))
    }
    if data.attempts.filter({ Calendar.current.isDate($0.date, inSameDayAs: now) }).count >= StudyPlanner.dailyLimit {
      return .doneForToday
    }
    let roots = data.questions.filter(\.isMistake)
    let first = StudyPlanner.exposureHistory(data, through: now).1
    let states = roots.map { ($0, StudyPlanner.status(for: $0, in: data, first: first, now: now)) }
      .filter { !$0.1.mastered }
    let today = Calendar.current.startOfDay(for: now)
    if let missing = states.filter({ $0.1.due <= today }).first(where: {
      !StudyPlanner.canUse($0.0, data: data) && StudyPlanner.variants(for: $0.0, in: data).isEmpty
    }) {
      return .needsMaterial(missing.0)
    }
    if let due = states.map({ $0.1.due }).filter({ $0 > today }).min() { return .awaiting(due) }
    if coverage.attention > 0 || coverage.unconfiguredExams > 0 || data.exams.isEmpty {
      return .checkPapers
    }
    if data.exams.allSatisfy({ $0.score?.absent == true }) { return .absentOnly }
    return roots.isEmpty ? .noMistakes : .maintained
  }
}
