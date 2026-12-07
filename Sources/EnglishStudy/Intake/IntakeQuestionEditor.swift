import SwiftUI

struct IntakeQuestionEditor: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  @State private var q: StudyQuestion
  @State private var options: String
  @State private var previewID: UUID?
  @State private var previewRole = "试卷"
  @State private var error = ""
  @State private var menuGrade: String
  private let opening: StudyQuestion
  let advance: (() -> Void)?
  let position: String?
  init(question: StudyQuestion, position: String? = nil, advance: (() -> Void)? = nil) {
    self.position = position
    self.advance = advance
    opening = question
    _q = State(initialValue: question)
    _options = State(initialValue: question.options.joined(separator: "\n"))
    _menuGrade = State(initialValue: question.manualWrong.map { $0 ? "人工判错" : "人工判对" } ?? "对照答案")
  }
  private var pages: [PageAsset] { store.data.pages.filter { $0.examID == q.examID } }
  private var rolePages: [PageAsset] {
    pages.filter { $0.role == previewRole }.sorted { $0.order < $1.order }
  }
  private var linked: [PageAsset] { pages.filter { q.pageIDs.contains($0.id) } }
  private var suggestions: [(PageAsset, String)] {
    guard !q.number.isEmpty else { return [] }
    return pages.compactMap { p in
      guard ["答题卡", "参考答案"].contains(p.role),
        let values = IntakeReader.evidence(on: p)[ExamCoverage.normalizedNumber(q.number)],
        values.count == 1, let ans = values.first, ans != "?"
      else { return nil }
      return (p, ans)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 8) {
          Text(position ?? "校对题目").font(StudyUI.title)
          Text(store.data.exams.first(where: { $0.id == q.examID })?.name ?? "题库").foregroundStyle(
            StudyUI.secondary)
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("存为待核") { save(false) }
        if let advance {
          Button("跳过此题") { advance() }
          Button("确认并继续") { save(true, continuing: true) }
            .studyPrimary().keyboardShortcut(.defaultAction)
        } else {
          Button("确认并入库") { save(true) }.studyPrimary().keyboardShortcut(
            .defaultAction)
        }
      }
      if store.data.exams.first(where: { $0.id == q.examID })?.score?.absent == true {
        Text("本卷登记为缺考。请先核实考勤：确有学生作答时，在「成绩与学习周报」更正缺考，再确认原答。")
          .font(StudyUI.body.weight(.semibold))
      }
      if !error.isEmpty {
        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(StudyUI.text).font(
          StudyUI.body)
      }
      HSplitView {
        evidence.frame(minWidth: 265)
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
              StudyTextInput("题号", text: $q.number).frame(width: 95)
              StudySelect(
                "题型", selection: $q.kind,
                options:
                  Array(Set(["阅读理解", "七选五", "完形填空", "语法填空", "听力", "应用文写作", "读后续写", "其他", q.kind]))
                  .sorted().map { ($0, $0) })

            }
            editor(StudyPlanner.isListening(q) ? "听力原文（交卷后查看）" : "阅读材料或上下文", text: $q.passage, min: 52)
            editor(StudyPlanner.isListening(q) ? "题干及答前要看的文字信息" : "题干", text: $q.prompt, min: 44)
            editor("选项（按 A、B、C 顺序，每行一项）", text: $options, min: 50)
            if !suggestions.isEmpty { suggestionsPanel }
            VStack(alignment: .leading, spacing: 8) {
              Text("学生原答与答案").font(StudyUI.body.weight(.semibold))
              StudyTextInput("学生原答；确认未作答可留空并选人工判错", text: $q.studentAnswer)
              StudyTextInput("参考答案（可接受答案用 | 隔开）或写作评分依据", text: $q.answer)
              StudySelect(
                "判定方式", selection: $menuGrade, options: ["对照答案", "人工判错", "人工判对"].map { ($0, $0) })
            }
            diagnosisPanel
            StudyTextInput("具体考点（可手填，留空为待标注）", text: $q.skill)
            StudyTextInput(
              "错因记录（选填）",
              text: Binding(
                get: { q.cause },
                set: {
                  q.cause = $0
                  q.causeConfirmed = false
                }))
            if !q.cause.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              Toggle(
                "学生已核实这条错因",
                isOn: Binding(get: { q.causeConfirmed == true }, set: { q.causeConfirmed = $0 })
              )
            }
            editor("解析、证据句或老师批注", text: $q.explanation, min: 42)
            if q.kind == "听力" {
              StudySelect(
                "匹配音频", selection: $q.audioFile,
                options: [(nil, "暂缺音频")]
                  + pages.filter { $0.role == "听力" }.map { (Optional($0.file), $0.name) })
            }
            if !q.revisions.isEmpty {
              DisclosureGroup("查看更正记录（\(q.revisions.count)）") {
                ForEach(Array(q.revisions.enumerated()), id: \.offset) { _, v in
                  Text(v).font(StudyUI.caption).frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
          }.padding(.horizontal, 16)
        }.frame(minWidth: 340)
      }
    }.padding(24).frame(minWidth: 775, idealWidth: 1010, minHeight: 510, idealHeight: 680)
      .studyTheme()
      .onAppear { choosePage() }
      .onChange(of: previewRole) { _, _ in choosePage() }
  }
  private func editor(_ title: String, text: Binding<String>, min: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      TextEditor(text: text).studyEditor().frame(minHeight: min)
    }
  }

  private var diagnosisPanel: some View {
    var current = q
    current.options = options.components(separatedBy: .newlines).map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }.filter { !$0.isEmpty }
    current.manualWrong = menuGrade == "对照答案" ? nil : menuGrade == "人工判错"
    let proposal = IntakeDiagnosis.suggest(for: current)
    return VStack(alignment: .leading, spacing: 8) {
      if let proposal {
        HStack(spacing: 8) {
          Text("建议考点 · " + proposal.skill).font(StudyUI.body.weight(.semibold))
          Spacer()
          if q.skill != proposal.skill { Button("采用考点") { q.skill = proposal.skill } }
        }
        Text(proposal.evidence).font(StudyUI.body).textSelection(.enabled).studyHand()
        if let cause = proposal.possibleCause {
          Text("候选错因 · " + cause).font(StudyUI.body)
          Text("向学生核实：" + proposal.check).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
          if q.cause.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button("学生已核实，记录此错因") {
              q.cause = cause
              q.causeConfirmed = true
            }
          }
        }
      } else {
        Text("未找到明确考点线索，可手工标注。").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
  }

  private var suggestionsPanel: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("同卷同题号的候选答案").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      ForEach(suggestions, id: \.0.id) { p, answer in
        Button {
          link(p)
          if p.role == "答题卡" { q.studentAnswer = answer } else { q.answer = answer }
          previewRole = p.role
          previewID = p.id
        } label: {
          Text("采用\(p.role) · \(p.name) → \(answer)").lineLimit(1)
        }
      }
    }
  }
  private var evidence: some View {
    VStack(alignment: .leading, spacing: 8) {
      StudySegments(
        "对照原页", selection: $previewRole, options: ["试卷", "答题卡", "参考答案"].map { ($0, $0) })
      if !rolePages.isEmpty {
        StudySelect(
          "本卷页面", selection: $previewID, options: rolePages.map { (Optional($0.id), $0.name) })
        if let p = rolePages.first(where: { $0.id == previewID }) {
          IntakeImage(page: p)
          HStack(spacing: 8) {
            Button(q.pageIDs.contains(p.id) ? "取消关联此页" : "关联此页") {
              if q.pageIDs.contains(p.id) { q.pageIDs.removeAll { $0 == p.id } } else { link(p) }
            }
            Button("放大原件") { NSWorkspace.shared.open(store.fileURL(p.file)) }
          }
          if previewRole == "试卷", !p.text.isEmpty {
            Button("追加本页识别文字到材料") {
              q.passage += (q.passage.isEmpty ? "" : "\n") + p.text
              link(p)
            }
          }
        }
      } else {
        ContentUnavailableView("尚未导入\(previewRole)", systemImage: "doc")
      }
      Divider()
      Text("已关联 \(linked.count) 页").font(StudyUI.body.weight(.semibold))
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          ForEach(linked) { p in
            Button(p.role + " · " + p.name) {
              previewRole = p.role
              previewID = p.id
            }
          }
        }
      }
    }.padding(.trailing, 16)
  }
  private func choosePage() {
    if rolePages.contains(where: { $0.id == previewID }) { return }
    previewID = rolePages.first(where: { q.pageIDs.contains($0.id) })?.id ?? rolePages.first?.id
  }
  private func link(_ p: PageAsset) { if !q.pageIDs.contains(p.id) { q.pageIDs.append(p.id) } }

  private func save(_ confirm: Bool, continuing: Bool = false) {
    var final = q
    func strip(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    final.number = ExamCoverage.normalizedNumber(q.number)
    final.prompt = strip(q.prompt)
    final.answer = strip(q.answer)
    final.studentAnswer = strip(q.studentAnswer)
    final.skill = strip(q.skill)
    final.passage = strip(q.passage)
    final.options = options.components(separatedBy: .newlines).map(strip).filter { !$0.isEmpty }
    final.confirmed = confirm
    if strip(q.cause).isEmpty { final.causeConfirmed = false }
    final.manualWrong = menuGrade == "对照答案" ? nil : menuGrade == "人工判错"
    guard !final.number.isEmpty else {
      error = "请填写题号或主观题名称。"
      return
    }
    if confirm, let reason = ExamCoverage.invalidAssessment(final) {
      error = reason + " 可先存为待核。"
      return
    }
    let current = store.data.questions.first(where: { $0.id == final.id })
    if let current, current != opening {
      error = "这道题已由另一处修改，请关闭后重新打开。"
      return
    }
    if current == nil, !store.data.exams.contains(where: { $0.id == q.examID }) {
      error = "找不到对应考试，请重新打开批次。"
      return
    }
    if let old = current, old != final {
      let stamp = Date().formatted(date: .abbreviated, time: .shortened)
      final.revisions.append(
        "\(stamp) · 原题号 \(old.number)，原作答 \(old.studentAnswer.isEmpty ? "空白" : old.studentAnswer)，原答案 \(old.answer)，原考点 \(old.skill)，\(old.confirmed ? "已确认" : "待核")"
      )
      if old.answer != final.answer || old.studentAnswer != final.studentAnswer
        || old.skill != final.skill || old.manualWrong != final.manualWrong
        || old.confirmed != final.confirmed || old.prompt != final.prompt
        || old.passage != final.passage || old.options != final.options
      {
        final.correctedAt = Date()
      }
    } else if current == nil {
      final.correctedAt = Date()
    }
    let ok = store.update { data in
      if let i = data.questions.firstIndex(where: { $0.id == final.id }) {
        data.questions[i] = final
      } else {
        data.questions.append(final)
      }
    }
    if ok {
      if continuing, let advance { advance() } else { dismiss() }
    } else {
      error = store.notice ?? "本题保存失败，请检查后重试。"
    }
  }
}
