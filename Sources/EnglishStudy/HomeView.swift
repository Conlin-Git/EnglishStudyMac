import SwiftUI

struct HomeView: View {
  @EnvironmentObject private var store: StudyStore
  let demo: Bool
  let openDemo: () -> Void
  let select: (Route) -> Void
  let openExam: (UUID) -> Void
  var startShort: (ShortPractice) -> Void
  var findMaterial: (UUID) -> Void
  var restoreBackup: (() -> Void)? = nil
  @State private var recordingScore = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        Text(demo ? "独立演示题库 · 2027 届" : "四川绵阳 · 2027 届高三英语")
          .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        Text("学习概览").font(StudyUI.title)
        if store.data.exams.isEmpty {
          VStack(alignment: .leading, spacing: 16) {
            Label("从最近一次考试开始", systemImage: "doc.viewfinder").font(StudyUI.section)
            Text("手边只有成绩单，可以先记下老师批出的总分。拿到卷子后，再选一道丢分题核对原答和依据。")
              .foregroundStyle(StudyUI.secondary)
            HStack {
              Button("先记一次成绩") { recordingScore = true }.studyPrimary()
              Button("导入试卷和答题卡") { select(.intake) }
              if !demo { Button("用演示卷体验") { openDemo() } }
            }
            if !demo, let restoreBackup {
              Button("从 1.4 题库备份恢复…", action: restoreBackup)
                  .help("在 1.4 中从「我的本地题库」备份，然后选择该备份文件夹。")
            }
          }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(StudyUI.surface, in: RoundedRectangle(cornerRadius: 8))
        } else {
          let coverage = store.coverageCounts
          let known = store.learningData.questions.filter(\.isMistake).count
          studentStart(StudentStart.assess(store.learningData, coverage: coverage))
          HStack(alignment: .top, spacing: 8) {
            shortcut(
              "试卷核对", "\(store.data.exams.count) 份卷",
              coverage.attention > 0
                ? "\(coverage.attention) 项待处理"
                : (coverage.unconfiguredExams > 0 ? "有试卷待填题号清单" : "查看逐题核对结果"),
              "doc.text.magnifyingglass", .intake)
            shortcut("个人薄弱点", "\(known) 道已确认错题", "查看证据和错因", "scope", .weakness)
            shortcut("七天学习单", "安排专项复习", "查看步骤、练习和复测", "calendar", .plan)
          }
          Button("查看卷面成绩与学习周报") { select(.report) }
          Divider()
          Text("最近的试卷").font(StudyUI.section)
          ForEach(store.data.exams.sorted { $0.date > $1.date }.prefix(5)) { exam in
            Button {
              openExam(exam.id)
            } label: {
              HStack(spacing: 8) {
                Image(systemName: "doc.text").foregroundStyle(StudyUI.text)
                Text(exam.name)
                Spacer()
                Text(exam.date, style: .date).foregroundStyle(StudyUI.secondary)
                Image(systemName: "chevron.right").foregroundStyle(StudyUI.secondary)
              }.padding(.vertical, 6).contentShape(Rectangle())
            }.studyRowButton().help("打开这份卷的材料与逐题核对结果")
          }
        }
      }.padding(24).frame(maxWidth: 1020, alignment: .leading).frame(
        maxWidth: .infinity, alignment: .leading)
    }.sheet(isPresented: $recordingScore) {
      IntakeNewExam(withTotal: true) { exam in
        if store.update({ $0.exams.append(exam) }) {
          recordingScore = false
          select(.report)
        }
      }
    }
  }
  @ViewBuilder private func studentStart(_ state: StudentStart) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      switch state {
      case .practice(let task):
        Text("今天先练 · " + (task.skill ?? "原题订正")).font(StudyUI.section)
        if let e = task.evidence {
          Text(
            "已核 " + String(e.items.count) + " 次同考点原卷作答，其中 " + String(e.wrong.count) + " 次失分。"
              + (e.crossExam ? "多份卷在不同材料上出现过失分。" : "当前证据仍有限。"))
          if e.wrong.count == e.items.count {
            Text("目前仅录入错答，可补同考点做对的题。").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
          }
        }
        Text(task.source).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        let originals = task.items.filter { $0.id == $0.root.id }.count
        let fresh = task.items.filter(\.fresh).count
        let familiar = task.items.count - originals - fresh
        let parts = [(originals, "道原题"), (fresh, "道新材料题"), (familiar, "道已见材料题")].filter { $0.0 > 0 }
        Text(parts.map { String($0.0) + $0.1 }.joined(separator: "、") + "。先独立作答，提交后再核对依据。")
        if task.items.allSatisfy({
          !StudyPlanner.isWriting($0.question) && !StudyPlanner.isListening($0.question)
        }) {
          Text("建议先留 10 分钟，按自己的速度完成。").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        }
        Button("开始短练（" + String(task.items.count) + " 题）") { startShort(task) }.studyPrimary()
      case .doneForToday:
        Text("今日题量已完成").font(StudyUI.section)
        Text("回看今天猜对或需要提示的题，补一句下次准备怎么做。")
        PracticeCorrectionShelf()
      case .awaiting(let date):
        Text("下次到期复习 · " + date.formatted(.dateTime.month().day())).font(StudyUI.section)
        Text("今天可以回看订正。到期后再用不同材料检验。")
        PracticeCorrectionShelf()
      case .needsMaterial(let root):
        Text("这道错题缺少可用练习材料").font(StudyUI.section)
        Text(StudyPlanner.isListening(root) ? "请补齐原音频并核对听力题。" : "核对这道题的材料与答案，或补一道已审核的同考点题。")
        if StudyPlanner.isListening(root), let id = root.examID {
          Button("打开这份试卷") { openExam(id) }
        } else {
          Button("补充练习材料") { findMaterial(root.id) }
        }
      case .checkPapers:
        Text("先核对一份原卷").font(StudyUI.section)
        Text("把卷面、学生原答和批改答案对应起来，核实一道错题后即可安排练习。")
        Button("打开试卷与答题卡") { select(.intake) }.studyPrimary()
      case .absentOnly:
        Text("已登记的考试均为缺考").font(StudyUI.section)
        Button("导入有实际作答的试卷") { select(.intake) }
      case .noMistakes:
        Text("这批已核作答里没有错题").font(StudyUI.section)
        Text("可以查看卷面分项，或导入下一份已批改的卷子。")
        Button("查看卷面分项") { select(.report) }
      case .maintained:
        Text("当前没有到期的短练").font(StudyUI.section)
        Button("回看本周学习记录") { select(.report) }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
  }

  private func shortcut(
    _ title: String, _ value: String, _ detail: String, _ symbol: String, _ page: Route
  ) -> some View {
    Button {
      select(page)
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        Label(title, systemImage: symbol).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        Text(value).font(StudyUI.section)
        HStack {
          Text(detail).font(StudyUI.body)
          Image(systemName: "chevron.right").font(StudyUI.caption)
        }.foregroundStyle(StudyUI.text)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }.studyCardButton()
  }
}
