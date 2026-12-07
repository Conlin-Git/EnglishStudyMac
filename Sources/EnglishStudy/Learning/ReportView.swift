import SwiftUI

struct ReportView: View {
  var openIntake: (() -> Void)? = nil
  var openPractice: ((UUID)->Void)? = nil
  var openExam: ((UUID)->Void)? = nil
  @State private var report = "卷面成绩"
  @EnvironmentObject private var store: StudyStore
  @State private var period = 7

  private var cutoff: Date { StudyPlanner.nextDay(Date(), 1 - period) }
  private var attempts: [Attempt] {
    let d = store.learningData
    return d.attempts.filter {
      $0.date >= cutoff && QuestionQuality.countsAsLearningEvidence($0, data: d)
    }
  }
  private var roots: [StudyQuestion] { store.learningData.questions.filter(\.isMistake) }
  private struct SkillRow: Identifiable {
    var id: String
    var mistakes: Int
    var exams: Int
    var original: [Attempt]
    var transfer: [Attempt]
    var mastered: Int
  }
  private var rows: [SkillRow] {
    let first = StudyPlanner.firstTransfers(store.learningData)
    return Dictionary(
      grouping: roots, by: { WeaknessAnalysis.skill(of: $0) ?? ("待细分 · " + $0.kind) }
    ).map {
      name, items in
      let ids = Set(items.map(\.id))
      let work = attempts.filter { ids.contains($0.parentID) }
      return SkillRow(
        id: name, mistakes: items.count, exams: Set(items.compactMap(\.examID)).count,
        original: work.filter { !$0.isTransfer },
        transfer: work.filter { $0.mode != UncuedCheck.mode && first.contains($0.id) && !$0.hinted },
        mastered: items.filter {
          StudyPlanner.status(for: $0, in: store.learningData, first: first).mastered
        }
        .count)
    }.sorted { a, b in
      if a.exams != b.exams { return a.exams > b.exams }
      if a.mistakes != b.mistakes { return a.mistakes > b.mistakes }
      return a.id < b.id
    }
  }
  private func score(_ attempts: [Attempt], independent: Bool = false) -> String {
    String(attempts.filter { $0.correct && (!independent || !$0.guessed) }.count) + " / "
      + String(attempts.count)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        Text("成绩与学习周报").font(StudyUI.title)
        StudySegments("报告内容", selection: $report, options: [("卷面成绩", "卷面成绩"), ("练习周报", "练习周报")])
        if report == "卷面成绩" {
          ScoreReport(openIntake: openIntake, openPractice: openPractice, openExam: openExam)
        } else {
          PracticeCorrectionShelf()
          StudySegments("统计区间", selection: $period, options: [(7, "近 7 天"), (30, "近 30 天")])
          Text(
            cutoff.formatted(date: .abbreviated, time: .omitted) + " 至 "
              + Date().formatted(date: .abbreviated, time: .omitted)
          ).foregroundStyle(StudyUI.secondary)
          HStack(spacing: 8) {
            metric("完成练习", String(attempts.count) + " 道")
            metric(
              "学习天数",
              String(Set(attempts.map { Calendar.current.startOfDay(for: $0.date) }).count) + " 天")
            metric("累计确认错题", String(roots.count) + " 道")
          }
          uncuedReport
          if rows.isEmpty {
            ContentUnavailableView(
              "暂无考点记录", systemImage: "chart.bar", description: Text("确认错题后可在这里查看原题和新材料的练习表现。"))
          } else {
            Text("考点表现").font(StudyUI.section)
            Text("原卷失分和掌握题数按累计记录统计，练习结果按所选日期统计。新材料只计首次无提示作答，猜对不计入独立答对数。专项练习开始前已知考点，成绩只用于观察专项表现。")
              .font(StudyUI.body).foregroundStyle(
                StudyUI.secondary)
            ForEach(rows) { r in
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  Text(r.id).font(StudyUI.body.weight(.semibold))
                  Spacer()
                  Text(String(r.mistakes) + " 道原卷错题 · " + String(r.exams) + " 份试卷").font(
                    StudyUI.caption
                  )
                  .foregroundStyle(StudyUI.secondary)
                }
                HStack(spacing: 16) {
                  counter("原题答对", score(r.original))
                  counter("常规练习 · 新材料独立答对", score(r.transfer, independent: true))
                  counter("暂时掌握", String(r.mastered) + " / " + String(r.mistakes))
                }
              }.studyPanel()
            }
            if attempts.contains(where: { $0.hinted || $0.guessed }) {
              Text(
                "本期使用提示 " + String(attempts.filter(\.hinted).count) + " 次，标记猜答 "
                  + String(attempts.filter(\.guessed).count) + " 次。"
              ).foregroundStyle(StudyUI.secondary)
            }
          }
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  private var uncuedReport: some View {
    let observed = UncuedCheck.observations(in: store.learningData, since: cutoff)
    return VStack(alignment: .leading, spacing: 8) {
      Text(UncuedCheck.mode).font(StudyUI.section)
      if observed.isEmpty {
        Text("本期暂无可统计的小测作答。可从「今日练习」尝试。").foregroundStyle(StudyUI.secondary)
      } else {
        Text("独立答对 " + score(observed, independent: true) + " 道　·　标记猜答 "
             + String(observed.filter(\.guessed).count) + " 道")
        Text("每题提交前都未显示考点。猜答计入作答数，猜对不计入独立答对数。")
          .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        DisclosureGroup("查看逐题记录") {
          ForEach(observed) { attempt in
            if let q = store.learningData.questions.first(where: { $0.id == attempt.questionID }) {
              VStack(alignment: .leading, spacing: 4) {
                Text(attempt.date.formatted(date: .abbreviated, time: .shortened) + "　" + q.skill + "　" + attempt.feedbackTitle(for: q))
                Text(q.prompt)
                Text("我的作答　" + (attempt.submittedChoiceText ?? attempt.response))
                  .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
  }
  private func metric(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(StudyUI.body).foregroundStyle(StudyUI.secondary)
      Text(value).font(StudyUI.section).monospacedDigit()
    }
    .frame(maxWidth: .infinity, alignment: .leading).studyPanel()
  }
  private func counter(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      Text(value).font(StudyUI.body.monospacedDigit())
    }
  }
}
