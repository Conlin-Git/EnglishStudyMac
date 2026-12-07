import SwiftUI

struct ScoreReport: View {
  @EnvironmentObject private var store: StudyStore
  var openIntake: (() -> Void)?
  var openPractice: ((UUID) -> Void)? = nil
  var openExam: ((UUID) -> Void)? = nil
  @State private var selected: UUID?
  @State private var editing: Exam?
  @State private var page: PageAsset?
  @State private var question: StudyQuestion?

  private var exams: [Exam] {
    store.data.exams.sorted { a, b in
      a.date == b.date ? a.id.uuidString < b.id.uuidString : a.date > b.date
    }
  }
  private func title(_ exam: Exam) -> String {
    [exam.date.formatted(date: .numeric, time: .omitted), exam.name, exam.variant].filter {
      !$0.isEmpty
    }.joined(separator: " · ")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let exam = exams.first(where: { $0.id == selected }) ?? exams.first {
        Text("选择试卷").font(StudyUI.caption)
        StudySelect(
          "选择试卷", selection: Binding(get: { exam.id }, set: { selected = $0 }),
          options: exams.map { ($0.id, title($0)) })
        HStack {
          Text("卷面成绩").font(StudyUI.section)
          Spacer()
          Button(exam.score == nil ? "录入本卷成绩" : "修改本卷成绩") { editing = exam }.studyPrimary()
        }
        if let score = exam.score {
          scoreDetails(score, exam: exam)
        } else {
          Text("先找出这份卷的批改成绩。只知道总分也可以保存，补上分项实得与满分后，这里会给出本卷的复盘起点。")
            .foregroundStyle(StudyUI.secondary)
        }
      } else {
        Text("先在「试卷与答题卡」建立一次考试，就能把老师批出的总分、分项和原题放在一起查看。")
        if let openIntake { Button("去建立考试", action: openIntake).studyPrimary() }
      }
    }
    .sheet(item: $editing) { exam in ScoreEditor(exam: exam) }
    .sheet(item: $page) { p in LearningPageView(url: store.fileURL(p.file), page: p) }
    .sheet(item: $question) { q in IntakeQuestionEditor(question: q) }
  }

  @ViewBuilder private func scoreDetails(_ score: ExamScore, exam: Exam) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if score.absent {
        Text("缺考").font(StudyUI.section)
        let conflicts = store.data.questions.filter {
          $0.examID == exam.id && ExamScore.hasOriginalResponse($0)
        }
        if !conflicts.isEmpty {
          Text("考勤待核：本卷另有已核实的学生作答。请查看下列原题，核实后更正缺考记录或原答。相关作答已暂停用于学习分析。")
            .font(StudyUI.body.weight(.semibold))
          ForEach(conflicts) { item in
            Button("核对第 " + item.number + " 题") { question = item }
          }
        } else {
          Text("本卷已登记为缺考。请选一份实际作答且有批改记录的试卷进行复盘。")
        }
      } else if let earned = score.earned, let max = score.maximum {
        Text(ExamScore.number(earned) + " / " + ExamScore.number(max) + " 分").font(StudyUI.title)
      } else {
        Text("总成绩待补").font(StudyUI.section)
      }
      if !score.source.isEmpty { Text("成绩出处　" + score.source).font(StudyUI.body) }
      if let id = score.sourcePageID {
        if let source = store.data.pages.first(where: { $0.id == id && $0.examID == exam.id }) {
          Button("查看成绩原页 · " + source.name) { page = source }
        } else {
          Text("原页已移除，可在修改成绩中重新选择。").font(StudyUI.caption)
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
    if !score.absent {
      reviewCard(score, exam: exam)
      if !score.lines.isEmpty {
        Text("本卷分项").font(StudyUI.section)
        ForEach(score.lines) { line in
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
              Text(line.category.label).font(StudyUI.body.weight(.semibold))
              Spacer()
              Text(ExamScore.number(line.earned) + " / " + ExamScore.number(line.maximum))
              Text("失 " + ExamScore.number(line.lost) + " 分").font(StudyUI.body.weight(.semibold))
            }
            if let (earlier, row) = ExamScore.previousLine(line, for: exam, in: exams) {
              Text(
                "前次同项同满分 · " + title(earlier) + " · " + ExamScore.number(row.earned) + " / "
                  + ExamScore.number(row.maximum)
              )
              .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
            }
            let related = ExamScore.related(line, examID: exam.id, learningData: store.learningData)
            if line.category == .other {
              Text("其他分项请对照原卷查看。").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
            } else if related.isEmpty {
              Text("当前没有可关联的本卷已核错题。").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
            } else {
              DisclosureGroup("查看同卷同题型已核错题（" + String(related.count) + " 道）") {
                ForEach(related) { q in
                  HStack {
                    Button {
                      question = q
                    } label: {
                      HStack {
                        Text("第 " + q.number + " 题")
                        Text(WeaknessAnalysis.skill(of: q) ?? "考点待细分")
                        Spacer()
                        Image(systemName: "chevron.right")
                      }
                    }.studyRowButton()
                    if let openPractice {
                      Button("去练习") { openPractice(q.id) }
                        .help("查看这道错题和同考点的练习安排")
                    }
                  }
                }
              }
            }
          }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
        }
        Text("失分取自所填卷面分项；关联的题号供回看，未录分项可继续补充。").font(StudyUI.caption).foregroundStyle(
          StudyUI.secondary)
      }
      let history = ExamScore.comparable(to: exam, in: exams)
      if !history.isEmpty {
        Text("同满分考试记录").font(StudyUI.section)
        Text("当前卷及此前最近两份同满分、有总成绩的卷。各卷难度和范围可能不同。").font(StudyUI.caption).foregroundStyle(
          StudyUI.secondary)
        ForEach(history) { other in
          if let e = other.score?.earned, let m = other.score?.maximum {
            HStack(spacing: 8) {
              Text(title(other)).fixedSize(horizontal: false, vertical: true)
              Spacer()
              Text(ExamScore.number(e) + " / " + ExamScore.number(m)).monospacedDigit()
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func reviewCard(_ score: ExamScore, exam: Exam) -> some View {
    let recordedLoss = score.lines.reduce(Decimal.zero) { $0 + $1.lost }
    VStack(alignment: .leading, spacing: 8) {
      Text("本卷先复盘").font(StudyUI.section)
      if let earned = score.earned, let maximum = score.maximum {
        let totalLoss = maximum - earned
        Text("全卷失 " + ExamScore.number(totalLoss) + " 分（卷面满分 " + ExamScore.number(maximum)
          + "）。已录分项对应 " + ExamScore.number(recordedLoss) + " 分失分。"
          + (totalLoss > recordedLoss ? "还有 " + ExamScore.number(totalLoss - recordedLoss) + " 分待按分项核对。" : ""))
      } else {
        Text("已录 " + String(score.lines.count) + " 个分项，共失 " + ExamScore.number(recordedLoss) + " 分。卷面总分待补。")
      }
      switch PaperReview.firstStep(for: exam, in: store.learningData) {
      case .absent:
        EmptyView()
      case .needsSections:
        Text("先对照批改卷，填入一项实得与满分。只有总分时，无法确定从哪个题型开始。")
        Button("补录本卷分项") { editing = exam }
      case .noKnownLoss:
        Text("已录分项均为满分。可检查批改卷上的其他分项，再决定本次要订正的题。")
        Button("核对本卷分项") { editing = exam }
      case .section(let line, let tied, let example):
        Text("先看" + line.category.rawValue + " · 实得 " + ExamScore.number(line.earned) + " / "
          + ExamScore.number(line.maximum) + "，失 " + ExamScore.number(line.lost) + " 分。")
          .font(StudyUI.body.weight(.semibold))
        if tied.count > 1 {
          Text(tied.map(\.rawValue).joined(separator: "、") + "并列已录失分最多。"
            + (example == nil ? "可任选一项，从批改卷找一道题。" : "先从这项的一道已核原题入手。"))
        } else {
          Text("按本卷已录分项的失分分值选择。未录分项可以继续补充。")
        }
        if let example {
          Text(line.category.reviewAction(for: example))
          HStack {
            Button("复盘第 " + example.number + " 题") { question = example }.studyPrimary()
            if let openPractice { Button("查看同考点练习") { openPractice(example.id) } }
          }
        } else {
          Text(line.category == .other ? "请从老师批注中找出对应的题号，核对扣分依据。"
            : "这一项还没有同卷已核错题。请从批改卷挑一道失分题，核对原答和评分依据。")
          if let openExam { Button("打开本卷核对", action: { openExam(exam.id) }).studyPrimary() }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
  }
}

struct ScoreEditor: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  let exam: Exam
  @State private var draft: ScoreInput
  @State private var error = ""
  @State private var clearing = false
  init(exam: Exam) {
    self.exam = exam
    _draft = State(initialValue: ScoreInput(exam.score))
  }
  private var pages: [PageAsset] {
    store.data.pages.filter { $0.examID == exam.id && ["试卷", "答题卡", "参考答案"].contains($0.role) }
      .sorted {
        if $0.role != $1.role { return $0.role < $1.role }
        return $0.order < $1.order
      }
  }
  private var available: [ScoreCategory] {
    ScoreCategory.allCases.filter { next in !draft.lines.contains { next.overlaps($0.category) } }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("录入卷面成绩").font(StudyUI.title)
      Text(exam.name).font(StudyUI.section)
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          StudySegments(
            "考试状态", selection: $draft.status,
            options: ScoreInput.Status.allCases.map { ($0, $0.rawValue) })
          if draft.status == .attended {
            HStack(spacing: 8) {
              field("卷面实得（选填）", "如 89.5", $draft.earned)
              field("卷面满分", "按本卷填写", $draft.maximum)
            }
            Text("分项成绩（选填）").font(StudyUI.section)
            ForEach($draft.lines) { $line in
              HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                  Text("题型").font(StudyUI.caption)
                  StudySelect(
                    "题型", selection: $line.category,
                    options: ScoreCategory.allCases
                      .filter { candidate in
                        !draft.lines.contains {
                          $0.id != line.id && candidate.overlaps($0.category)
                        }
                      }
                      .map { ($0, $0.label) })
                }
                field("实得", "实得", $line.earned).frame(width: 76)
                field("满分", "满分", $line.maximum).frame(width: 76)
                Button("移除") {
                  let id = line.id
                  draft.lines.removeAll { $0.id == id }
                }
              }
            }
            Button("添加分项", systemImage: "plus") {
              if let first = available.first { draft.lines.append(.init(category: first)) }
            }.disabled(available.isEmpty)
            Text("可只填已有成绩。写作按老师批分填写，合计栏和包含的小项选择一种。")
              .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
          }
          if draft.status == .absent && exam.score?.absent == false {
            Text("保存缺考状态后，本次考试的总分和分项会一起清除。").font(StudyUI.caption)
          }
          field("成绩出处", "如教师批改的答题卡第 2 页、学校成绩单", $draft.source)
          if !pages.isEmpty {
            Text("关联本卷原页（选填）").font(StudyUI.caption)
            StudySelect(
              "成绩原页", selection: $draft.sourcePageID,
              options: [(nil, "不关联原页")]
                + pages.map {
                  (
                    Optional($0.id),
                    $0.role + " · " + $0.name + " · 第 " + String($0.index + 1) + " 页"
                  )
                })
          }
        }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
      }
      if !error.isEmpty {
        Text(error).font(StudyUI.body.weight(.semibold)).fixedSize(
          horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        if exam.score != nil {
          Button("清除本卷成绩") { clearing = true }
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("保存成绩") {
          do { save(try draft.validated()) } catch { self.error = error.localizedDescription }
        }.studyPrimary().keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(minWidth: 570, idealWidth: 620, minHeight: 410, idealHeight: 580)
      .studyTheme()
      .confirmationDialog("清除本卷已录成绩？", isPresented: $clearing) {
        Button("清除成绩", role: .destructive) { save(nil) }
      } message: {
        Text("清除后可以对照成绩单重新录入，原卷和错题会保留。")
      }
  }

  private func field(_ label: String, _ prompt: String, _ value: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label).font(StudyUI.caption)
      StudyTextInput(prompt, text: value).accessibilityLabel(label)
    }
  }

  private func save(_ score: ExamScore?) {
    guard let position = store.data.exams.firstIndex(where: { $0.id == exam.id }),
      store.data.exams[position].score == exam.score
    else {
      error = "这份卷的成绩已发生变化，请重新打开后再修改。"
      return
    }
    if let id = score?.sourcePageID, !pages.contains(where: { $0.id == id }) {
      error = "成绩原页已移除，请重新选择或填写出处。"
      return
    }
    if store.update({ $0.exams[position].score = score }) {
      dismiss()
    } else {
      error = store.notice ?? "成绩保存失败，请重试。"
    }
  }
}
