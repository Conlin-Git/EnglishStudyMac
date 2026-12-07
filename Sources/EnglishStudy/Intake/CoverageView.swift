import SwiftUI

struct CoveragePanel: View {
  @EnvironmentObject private var store: StudyStore
  let exam: Exam
  let openPage: (PageAsset) -> Void
  let edit: (StudyQuestion) -> Void
  @State private var configuring = false
  @State private var expanded = false
  @State private var showVerified = false
  @State private var approvedRow: CoverageRow?
  @State private var confirmingPage: CoveragePageIssue?

  var body: some View {
    let report = ExamCoverage.report(exam: exam, in: store.data)
    let count = report.counts
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("整卷核账").font(StudyUI.body.weight(.semibold))
        Spacer()
        Button(count.unconfiguredExams > 0 ? "设置应有题号" : "编辑应有题号") { configuring = true }
      }
      Text(
        exam.score?.absent == true
          ? "本场登记缺考；有相反作答记录时请先核实考勤。"
          : count.unconfiguredExams > 0
            ? "尚未设置应有题号，整卷完整性待核。"
            : "应有 \(count.expected) 题 · 已核 \(report.rows.filter { $0.expected && $0.state == .verified }.count) 题"
      )
      .font(StudyUI.body)
      Text(
        "缺题 \(count.missing)　冲突 \(count.conflict)　待核 \(count.pending)　已标错待补答案 \(count.markedMissingKey)　异常页 \(count.unresolvedPages)"
      )
      .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      DisclosureGroup(isExpanded: $expanded) {
        if !report.pageIssues.isEmpty {
          ForEach(report.pageIssues) { issue in
            HStack(spacing: 8) {
              VStack(alignment: .leading) {
                Text(issue.page.name).lineLimit(1)
                Text(issue.message).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
              }
              Spacer()
              Button("检查原页") { openPage(issue.page) }
              Button("已逐页核实") { confirmingPage = issue }
            }
          }
          Divider()
        }
        Toggle("显示已核题目", isOn: $showVerified)
        let rows = report.rows.filter { showVerified || $0.state != .verified }
        if rows.isEmpty {
          Text(report.rows.isEmpty ? "设置应有题号或导入试卷后将在这里列出每题。" : "当前没有待处理题号。").foregroundStyle(
            StudyUI.secondary)
        }
        ForEach(rows) { row in
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
              Text(row.number.isEmpty ? "未编号" : row.number).font(StudyUI.body.weight(.semibold))
              Label(
                row.state.rawValue,
                systemImage: row.state == .verified ? "checkmark.circle" : "circle.dashed"
              ).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
              Spacer()
              if !row.pageIDs.isEmpty {
                StudyActionMenu(
                  "查看原页", icon: "doc.text",
                  actions: row.pageIDs.compactMap { id in
                    guard let p = store.data.pages.first(where: { $0.id == id }) else { return nil }
                    return StudyMenuAction(p.role + " · " + p.name) { openPage(p) }
                  })
              }
              if row.questions.isEmpty {
                Button("补题") { edit(draft(for: row)) }
              } else if row.questions.count == 1 {
                Button("核对记录") { edit(row.questions[0]) }
              } else {
                StudyActionMenu(
                  "核对同号记录",
                  actions: row.questions.map { q in
                    StudyMenuAction(q.prompt.isEmpty ? "未填写题干" : String(q.prompt.prefix(48))) {
                      edit(q)
                    }
                  })
              }
              if row.canResolveConflict || row.canIgnoreFalseDetection {
                Button(row.canResolveConflict ? "确认取舍" : "排除误识别") { approvedRow = row }
              }
            }
            Text(row.reasons.joined(separator: " ")).font(StudyUI.caption).foregroundStyle(
              StudyUI.secondary)
          }.padding(.vertical, 8)
          Divider()
        }
      } label: {
        Text(expanded ? "收起明细" : "查看题号与异常页").font(StudyUI.body)
      }
    }
    .studyPanel()
    .sheet(isPresented: $configuring) {
      CoverageNumbersEditor(exam: exam)
    }
    .alert(
      "核实当前证据",
      isPresented: Binding(get: { approvedRow != nil }, set: { if !$0 { approvedRow = nil } }),
      presenting: approvedRow
    ) { row in
      Button("取消", role: .cancel) {}
      Button(row.canResolveConflict ? "按已核记录处理" : "确认是误识别") {
        _ = store.update { d in
          if let i = d.exams.firstIndex(where: { $0.id == exam.id }) {
            var decisions = d.exams[i].coverageDecisions ?? [:]
            decisions[row.number] = row.fingerprint
            d.exams[i].coverageDecisions = decisions
          }
        }
      }
    } message: { row in
      Text(
        row.canResolveConflict
          ? "请先逐一对照相关原页，确认题号 \(row.number) 采用当前已核记录。来源或作答改变后会重新提示。"
          : "仅当此编号确属 OCR 误读或版面编号时排除。应考的题请加入应有题号清单。")
    }
    .alert(
      "已核对整页",
      isPresented: Binding(
        get: { confirmingPage != nil }, set: { if !$0 { confirmingPage = nil } }),
      presenting: confirmingPage
    ) { issue in
      Button("取消", role: .cancel) {}
      Button("确认此页已核清") {
        _ = store.update { d in
          if let i = d.exams.firstIndex(where: { $0.id == exam.id }) {
            var ids = Set(d.exams[i].checkedMaterialPageIDs ?? [])
            ids.insert(issue.id)
            d.exams[i].checkedMaterialPageIDs = Array(ids)
          }
        }
      }
    } message: { issue in
      Text("请先打开“\(issue.page.name)”，核实本页所有小题和答案已登记，或本页仅有材料、说明。")
    }
  }

  private func draft(for row: CoverageRow) -> StudyQuestion {
    let sourcePages = store.data.pages.filter { row.pageIDs.contains($0.id) }
    let candidates = sourcePages.filter { $0.role == "试卷" }.flatMap { p in
      IntakeReader.candidates(p.text).filter { $0.number == row.number }.map { (p, $0) }
    }
    var q = StudyQuestion(examID: exam.id, number: row.number)
    if candidates.count == 1, let (p, c) = candidates.first {
      q.kind = c.kind ?? q.kind
      q.passage = c.passage
      q.prompt = c.body
      q.options = c.options
      q.pageIDs = [p.id]
    }
    for role in ["答题卡", "参考答案"] {
      let hits = sourcePages.filter { $0.role == role }.compactMap { p in
        IntakeReader.evidence(on: p)[row.number].map { (p, $0) }
      }
      if hits.count == 1, let (p, values) = hits.first, values.count == 1, let a = values.first,
        a != "?"
      {
        if role == "答题卡" { q.studentAnswer = a } else { q.answer = a }
        q.pageIDs.append(p.id)
      }
    }
    if let suggested = IntakeDiagnosis.suggest(for: q) { q.skill = suggested.skill }
    return q
  }
}

private struct CoverageNumbersEditor: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  let exam: Exam
  @State private var value: String
  @State private var error = ""
  init(exam: Exam) {
    self.exam = exam
    _value = State(initialValue: (exam.expectedNumbers ?? []).joined(separator: ", "))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("应有题号").font(StudyUI.section)
      Text("按卷头和题页核实后填写。可混合使用范围、单题号和主观题名称。")
      Text("例如 1-20，23，25-27，56(1)，应用文，读后续写").font(StudyUI.caption).foregroundStyle(
        StudyUI.secondary)
      TextEditor(text: $value).studyEditor().frame(height: 112)
      if !error.isEmpty {
        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(StudyUI.text)
      }
      HStack(spacing: 8) {
        Spacer()
        Button("取消") { dismiss() }
        Button("保存清单") {
          do {
            let numbers = try ExamCoverage.expectedNumbers(value)
            if store.update({ d in
              if let i = d.exams.firstIndex(where: { $0.id == exam.id }) {
                d.exams[i].expectedNumbers = numbers.isEmpty ? nil : numbers
              }
            }) {
              dismiss()
            }
          } catch { self.error = error.localizedDescription }
        }.studyPrimary().keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 480).studyTheme()
  }
}
