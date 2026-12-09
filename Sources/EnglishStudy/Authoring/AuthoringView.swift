import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum AuthoringSection: String, CaseIterable {
  case drafting = "出题与审核"
  case sources = "真题来源"
}

struct AuthoringView: View {
  var focusID: UUID? = nil
  @EnvironmentObject private var store: StudyStore
  @State private var section = AuthoringSection.drafting
  @State private var mistakeID: UUID?
  @State private var sourceID: UUID?
  @State private var editingSource: ExamSource?
  @State private var editingDraft: StudyQuestion?
  @State private var practiceSource: ExamSource?
  @State private var settings = false
  @State private var generate: GenerationRequest?
  @State private var error = ""
  private var mistakes: [StudyQuestion] { store.learningData.questions.filter { $0.isMistake } }
  private var selectedMistake: StudyQuestion? { mistakes.first { $0.id == mistakeID } }
  private var relatedSources: [ExamSource] {
    guard let q = selectedMistake else { return store.data.sources }
    return store.data.sources.sorted { lhs, rhs in
      let a = AuthoringSources.score(lhs, for: q)
      let b = AuthoringSources.score(rhs, for: q)
      return a == b ? lhs.title < rhs.title : a > b
    }
  }
  private var selectedSource: ExamSource? { store.data.sources.first { $0.id == sourceID } }
  private var drafts: [StudyQuestion] {
    store.data.questions.filter {
      $0.origin == "原创" && $0.parentID != nil && $0.authorReview != "旧版 · 保留既往作答"
        && (mistakeID == nil || $0.parentID == mistakeID)
    }.reversed()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 8) {
          Text("出题工作台").font(StudyUI.title)
          Text("选择错题与真题参照，审核通过后可加入学生练习。")
            .font(StudyUI.body).foregroundStyle(StudyUI.secondary)
        }
        Spacer(minLength: 8)
        Button {
          settings = true
        } label: {
          Label("模型设置", systemImage: "slider.horizontal.3")
        }
      }
      StudySegments(
        "工作区", selection: $section, options: AuthoringSection.allCases.map { ($0, $0.rawValue) }
      )
      .frame(maxWidth: 320, alignment: .leading)
      ScrollView {
        Group {
          if section == .sources { sourceList } else { workshop }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
      }
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .studyTheme()
    .sheet(item: $practiceSource) { SourceQuestionsView(source: $0) }
    .sheet(item: $editingSource) { SourceEditor(source: $0) }
    .sheet(item: $editingDraft) { DraftEditor(draft: $0) }
    .sheet(item: $generate) { GeneratorSheet(request: $0) }
    .sheet(isPresented: $settings) { AuthoringSettings() }
    .alert("来源无法打开", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } }))
    {
      Button("好") {}
    } message: {
      Text(error)
    }
    .onChange(of: mistakeID) { _, _ in selectMatchedSource() }
    .onChange(of: focusID) { _, _ in applyFocus() }
    .onAppear { applyFocus() }
  }
  private func applyFocus() {
    if let focusID, mistakes.contains(where: { $0.id == focusID }) {
      section = .drafting
      mistakeID = focusID
    } else if selectedMistake == nil {
      mistakeID = mistakes.first?.id
    }
    selectMatchedSource()
  }
  private func selectMatchedSource() {
    guard let q = selectedMistake else {
      sourceID = nil
      return
    }
    sourceID = relatedSources.first(where: { AuthoringSources.score($0, for: q) > 0 })?.id
  }
  private var sourceList: some View {
    LazyVStack(alignment: .leading, spacing: 16) {
      Button {
        editingSource = ExamSource()
      } label: {
        Label("添加来源", systemImage: "plus")
      }.studyPrimary()
      ForEach(store.data.sources) { source in
        VStack(alignment: .leading, spacing: 8) {
          Text(source.title).font(StudyUI.section)
          if !source.notes.isEmpty {
            Text(source.notes).font(StudyUI.body).foregroundStyle(StudyUI.secondary)
              .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).studyHand()
          }
          if !source.skills.isEmpty {
            Text(source.skills.joined(separator: " · ")).font(StudyUI.caption).foregroundStyle(
              StudyUI.secondary)
          }
          HStack(spacing: 8) {
            Button("查看题目") { practiceSource = source }
            Button("编辑来源") { editingSource = source }
            if let url = URL(string: source.url),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            {
              Link(destination: url) {
                Label("打开网页", systemImage: "arrow.up.right")
              }.foregroundStyle(StudyUI.text).studyHand()
            }
            if let file = source.file {
              Button("打开附件") {
                let url = store.fileURL(file)
                guard FileManager.default.fileExists(atPath: url.path), NSWorkspace.shared.open(url)
                else {
                  error = "找不到或无法打开本地附件。"
                  return
                }
              }
            }
          }.padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyPanel()
      }
    }
  }
  private var workshop: some View {
    VStack(alignment: .leading, spacing: 24) {
      if mistakes.isEmpty {
        ContentUnavailableView(
          "还没有已确认的错题", systemImage: "text.badge.checkmark",
          description: Text("先在导入校对中核实学生作答与参考答案。")
        )
        .frame(maxWidth: .infinity, minHeight: 150)
      } else {
        VStack(alignment: .leading, spacing: 16) {
          AuthoringField("关联错题") {
            StudySelect(
              "关联错题", selection: $mistakeID,
              options: [(UUID?.none, "全部错题的草稿")] + mistakes.map { (Optional($0.id), label($0)) })
          }
          if let q = selectedMistake {
            let focus = [q.skill, q.cause].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            if !focus.isEmpty { Text(focus).font(StudyUI.body).foregroundStyle(StudyUI.secondary) }
            AuthoringField("真题参照") {
              StudySelect(
                "真题参照", selection: $sourceID,
                options: [(UUID?.none, "仅围绕原错题")]
                  + relatedSources.map { (Optional($0.id), $0.title) })
            }
            if let s = selectedSource, !s.notes.isEmpty {
              Text(s.notes).font(StudyUI.body).foregroundStyle(StudyUI.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).studyHand()
            }
            HStack(spacing: 8) {
              Button {
                generate = GenerationRequest(parent: q, source: selectedSource)
              } label: {
                Label("生成原创题", systemImage: "sparkles")
              }.studyPrimary()
              Button {
                editingDraft = StudyQuestion(
                  kind: q.kind, skill: q.skill, origin: "原创",
                  parentID: q.id, sourceID: sourceID)
              } label: {
                Label("手工编题", systemImage: "square.and.pencil")
              }
            }
          }
        }.studyPanel()
      }
      VStack(alignment: .leading, spacing: 16) {
        Text("原创题审核").font(StudyUI.section)
        if drafts.isEmpty {
          Text("当前范围内没有待处理的原创题。").font(StudyUI.body).foregroundStyle(StudyUI.secondary)
        } else {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(drafts) { q in
              Button {
                if q.authorRequest != nil,
                  let parent = mistakes.first(where: { $0.id == q.parentID })
                {
                  generate = GenerationRequest(
                    parent: parent,
                    source: store.data.sources.first(where: { $0.id == q.sourceID }), pending: q)
                } else {
                  editingDraft = q
                }
              } label: {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 8) {
                    Text(
                      q.authorRequest != nil ? "待生成的原创题" : (q.prompt.isEmpty ? "未填写题干" : q.prompt)
                    )
                    .font(StudyUI.body).lineLimit(2)
                    Text(q.skill.isEmpty ? q.kind : q.skill).font(StudyUI.caption)
                      .foregroundStyle(StudyUI.secondary)
                  }
                  Spacer(minLength: 8)
                  Text(q.authorRequest != nil ? "待重试" : QuestionQuality.label(q, data: store.data))
                    .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                  Image(systemName: "chevron.right").foregroundStyle(StudyUI.secondary)
                }.padding(.horizontal, 8).padding(.vertical, 8)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }.studyRowButton(selected: q.id == editingDraft?.id)
            }
          }
        }
      }
    }
  }
  private func label(_ q: StudyQuestion) -> String {
    let exam = store.data.exams.first { $0.id == q.examID }?.name ?? "错题"
    return [exam, q.number.isEmpty ? q.kind : "第" + q.number + "题", String(q.prompt.prefix(40))]
      .joined(separator: " · ")
  }
}

private struct SourceEditor: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  @State var source: ExamSource
  @State private var attachment: URL?
  @State private var skillsText = ""
  @State private var error = ""
  @State private var saveTask: Task<Void, Never>?
  private var saving: Bool { saveTask != nil }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("真题来源").font(StudyUI.title)
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(alignment: .top, spacing: 8) {
            AuthoringField("卷名、篇名与题号") { StudyTextInput("例如 全国二卷阅读 A 篇第 22 题", text: $source.title) }
            AuthoringField("年份") { StudyTextInput("例如 2025", text: $source.year) }.frame(width: 100)
          }
          AuthoringField("来源网址") { StudyTextInput("https://", text: $source.url) }
          AuthoringField("考点") { StudyTextInput("多个考点用顿号分隔", text: $skillsText) }
          AuthoringField("核对记录与考查方法") {
            StudyTextInput("记录考点和核对依据", text: $source.notes, axis: .vertical).lineLimit(3...6)
          }
          HStack(spacing: 8) {
            Button("选择 PDF 或照片") {
              let panel = NSOpenPanel()
              panel.allowedContentTypes = [.pdf, .image]
              if panel.runModal() == .OK { attachment = panel.url }
            }.disabled(saving)
            Text(attachment?.lastPathComponent ?? (source.file == nil ? "可选附件" : "已保存本地附件"))
              .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
          }
        }.padding(1)
      }
      AuthoringNotice(text: error)
      HStack(spacing: 8) {
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(saving ? "正在准备附件…" : "保存来源") { save() }
          .studyPrimary().keyboardShortcut(.defaultAction).disabled(saving)
      }
    }.padding(24).frame(width: 590, height: 520).studyTheme()
      .onAppear { skillsText = source.skills.joined(separator: "、") }
      .onDisappear { saveTask?.cancel() }
  }
  private func save() {
    source.title = AuthoringText.clean(source.title)
    source.url = AuthoringText.clean(source.url)
    guard !source.title.isEmpty else {
      error = "请填写可识别的卷名或篇名。"
      return
    }
    if !source.url.isEmpty {
      guard let url = URL(string: source.url), url.host != nil,
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
      else {
        error = "来源网址应以 https:// 或 http:// 开头。"
        return
      }
    }
    guard !source.url.isEmpty || attachment != nil || source.file != nil else {
      error = "请添加网页来源或本地附件。"
      return
    }
    var s = source
    s.skills = skillsText.components(separatedBy: CharacterSet(charactersIn: "，,、")).map(
      AuthoringText.clean
    ).filter { !$0.isEmpty }
    saveTask = Task { [attachment] in
      defer { saveTask = nil }
      do {
        var asset: PreparedStudyAsset?
        if let attachment {
          let prepared = try await store.prepareAsset(attachment)
          s.file = prepared.key
          asset = prepared
        }
        guard !Task.isCancelled else { return }
        if store.update(asset: asset, { data in
          if let i = data.sources.firstIndex(where: { $0.id == s.id }) {
            data.sources[i] = s
          } else {
            data.sources.append(s)
          }
        }) {
          dismiss()
        }
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
}

private struct AuthoringSettings: View {
  @Environment(\.dismiss) private var dismiss
  @AppStorage("EnglishStudy.Authoring.endpoint") private var savedEndpoint = ""
  @AppStorage("EnglishStudy.Authoring.model") private var savedModel = ""
  @AppStorage("EnglishStudy.Authoring.limit") private var savedLimit = 60
  @State private var endpoint = ""
  @State private var model = ""
  @State private var key = ""
  @State private var limitText = "60"
  @State private var removeKey = false
  @State private var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("联网出题设置").font(StudyUI.title)
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text("使用兼容 Chat Completions 的服务。密钥按接口地址保存到本机钥匙串。")
            .font(StudyUI.body).foregroundStyle(StudyUI.secondary)
          AuthoringField("完整接口地址") { StudyTextInput("包含 /chat/completions", text: $endpoint) }
          AuthoringField("模型名称") { StudyTextInput("填写服务提供方的模型名称", text: $model) }
          AuthoringField("新密钥") { SecureField("留空沿用该地址已存的密钥", text: $key, prompt:Text("留空沿用该地址已存的密钥").foregroundColor(StudyUI.secondary)) }
          Toggle("清除该地址已保存的密钥", isOn: $removeKey)
          AuthoringField("每月最多请求次数") {
            HStack(spacing: 8) {
              StudyTextInput("0 至 3000", text: $limitText).frame(maxWidth: 150)
              Button {
                changeLimit(by: -1)
              } label: {
                Image(systemName: "minus")
              }
              .accessibilityLabel("减少每月请求次数").help("减少一次")
              .disabled((Int(limitText) ?? 0) <= 0)
              Button {
                changeLimit(by: 1)
              } label: {
                Image(systemName: "plus")
              }
              .accessibilityLabel("增加每月请求次数").help("增加一次")
              .disabled((Int(limitText) ?? 0) >= 3000)
            }
          }
          Text("本月已发起 \(AuthoringUsage.calls) 次请求，用量合计 \(AuthoringUsage.tokens) tokens。生成和盲答分别计一次。")
            .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        }.padding(1)
      }
      AuthoringNotice(text: error)
      HStack(spacing: 8) {
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("保存设置") {
          do {
            guard let limit = Int(AuthoringText.clean(limitText)), (0...3000).contains(limit) else {
              throw AuthoringFailure("每月最多请求次数须为 0 至 3000 的整数。")
            }
            let url = try AuthoringCredentials.endpoint(endpoint)
            guard !AuthoringText.clean(model).isEmpty else {
              throw AuthoringFailure("请输入服务端提供的模型名称。")
            }
            if removeKey || !key.isEmpty {
              try AuthoringCredentials.save(removeKey ? "" : key, for: url)
            }
            savedEndpoint = url.absoluteString
            savedModel = AuthoringText.clean(model)
            savedLimit = limit
            dismiss()
          } catch { self.error = error.localizedDescription }
        }.studyPrimary().keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 550, height: 550).studyTheme()
      .onAppear {
        endpoint = savedEndpoint
        model = savedModel
        limitText = String(savedLimit)
      }
  }
  private func changeLimit(by delta: Int) {
    let current = min(3000, max(0, Int(AuthoringText.clean(limitText)) ?? savedLimit))
    limitText = String(min(3000, max(0, current + delta)))
  }

}
