import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

private struct ModelPrefs: DynamicProperty {
  @AppStorage("EnglishStudy.Authoring.endpoint") var endpoint = ""
  @AppStorage("EnglishStudy.Authoring.model") var name = ""
  @AppStorage("EnglishStudy.Authoring.limit") var limit = 60
  func client() throws -> AuthoringModel {
    guard !endpoint.isEmpty, !name.isEmpty else {
      throw AuthoringFailure("请先在出题工作台的“模型设置”中填写服务地址及模型名称。")
    }
    let url = try AuthoringCredentials.endpoint(endpoint)
    return AuthoringModel(endpoint: url, model: name, key: try AuthoringCredentials.read(for: url))
  }
}

struct GeneratorSheet: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  let request: GenerationRequest
  private var parent: StudyQuestion { request.parent }
  private var source: ExamSource? { request.source }
  @State private var format: GenerationFormat = .reading
  @State private var taskID: UUID?
  @State private var prompt = ""
  @State private var busy = false
  @State private var error = ""
  private var prefs = ModelPrefs()
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("预览后生成草稿").font(StudyUI.title)
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            "发送至 \(prefs.endpoint.isEmpty ? "尚未配置的模型服务" : prefs.endpoint)。请检查下方内容，移除可能残留的姓名、学校或考号。"
          )
          .font(StudyUI.body).foregroundStyle(StudyUI.secondary).textSelection(.enabled).studyHand()
          AuthoringField("练习题型") {
            StudySelect(
              "练习题型", selection: $format,
              options: GenerationFormat.allCases.map { ($0, $0.rawValue) }
            )
            .disabled(busy)
          }
          AuthoringField("即将发送的教学材料") {
            TextEditor(text: $prompt).accessibilityLabel("即将发送的教学材料")
              .studyEditor().frame(height: 210).disabled(busy)
          }
          DisclosureGroup("命题指令") {
            Text(AuthoringModel.generation + format.instructions).font(StudyUI.body)
              .foregroundStyle(StudyUI.secondary).textSelection(.enabled).studyHand()
          }
        }.padding(1)
      }
      AuthoringNotice(text: error)
      HStack(spacing: 8) {
        if busy {
          ProgressView().controlSize(.small)
          Text("正在生成原创题…").font(StudyUI.caption)
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
        Button("发送并生成") { Task { await generate() } }.studyPrimary()
          .disabled(busy || AuthoringText.clean(prompt).isEmpty)
      }
    }.padding(24).frame(width: 620, height: 550).studyTheme().interactiveDismissDisabled(busy)
      .onAppear {
        format =
          request.pending.flatMap { GenerationFormat(rawValue: $0.kind) }
          ?? GenerationFormat(parent: parent)
        taskID = request.pending?.id
        if let previous = request.pending?.authorRequest {
          prompt = previous
          return
        }
        let options = parent.options.joined(separator: " / ")
        prompt = AuthoringText.scrub(
          """
          原题类型：\(parent.kind)
          目标考点：\(parent.skill)
          错因：\(parent.cause)
          原材料：\(String(parent.passage.prefix(3000)))
          原题：\(parent.prompt)
          选项：\(options)
          原答 / 参考答案：\(parent.studentAnswer) / \(parent.answer)
          参照考法：\(source?.title ?? "同考点迁移")。\(source?.notes ?? "")
          """)
      }
  }
  @MainActor private func generate() async {
    guard !busy else { return }
    error = ""
    busy = true
    defer { busy = false }
    do {
      var job = StudyQuestion(
        kind: format.rawValue, skill: parent.skill, cause: parent.cause, origin: "原创",
        parentID: parent.id, sourceID: source?.id)
      if let taskID { job.id = taskID }
      job.authorRequest = prompt
      job.authorReview = "等待生成"
      guard
        store.update({ data in
          if let i = data.questions.firstIndex(where: { $0.id == job.id }) {
            data.questions[i] = job
          } else {
            data.questions.append(job)
          }
        })
      else { return }
      taskID = job.id
      let model = try prefs.client()
      try AuthoringUsage.reserve(limit: prefs.limit)
      let result = try await model.call([
        .init(role: "system", content: AuthoringModel.generation + format.instructions),
        .init(role: "user", content: prompt),
      ])
      AuthoringUsage.record(tokens: result.tokens)
      let g = try AuthoringModel.parse(result.text, as: AuthoringModel.Draft.self)
      guard format.accepts(g) else { throw AuthoringFailure("草稿题的材料、答案或选项不符合所选题型，请重试。") }
      let answer = AuthoringText.clean(g.answer)
      var draft = StudyQuestion(
        id: job.id, kind: format.rawValue, passage: g.passage, prompt: g.prompt, options: g.options,
        answer: g.options.isEmpty ? answer : answer.uppercased(), explanation: g.explanation,
        skill: parent.skill, cause: parent.cause, origin: "原创", parentID: parent.id,
        sourceID: source?.id)
      draft.authorReview = "联网生成 · 待审"
      var review = QuestionQualityRecord()
      review.locator = source?.title ?? ""
      review.method = g.method ?? ""
      review.excerpt = g.excerpt ?? ""
      review.distractors = g.distractors ?? [:]
      review.alternatives = g.alternatives ?? ""
      draft.quality = review
      if AuthoringText.duplicate(draft, among: store.data.questions) {
        throw AuthoringFailure("生成题与现有题目过于相似。请更换情境后重试。")
      }
      if store.update({ data in
        if let i = data.questions.firstIndex(where: { $0.id == job.id && $0.authorRequest != nil })
        {
          data.questions[i] = draft
        }
      }) {
        dismiss()
      }
    } catch { self.error = error.localizedDescription }
  }
}

struct DraftEditor: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  @State private var draft: StudyQuestion
  @State private var review: QuestionQualityRecord
  @State private var optionLines: String
  @State private var reviewer = ""
  @State private var checked = false
  @State private var issue = ""
  @State private var message = ""
  @State private var blindOpen = false
  @State private var pickAudio = false
  @State private var preparedAudio: PreparedStudyAsset?
  @State private var preparingAudio = false
  let initial: StudyQuestion
  init(draft q: StudyQuestion) {
    initial = q
    _draft = State(initialValue: q)
    _review = State(initialValue: q.quality ?? QuestionQualityRecord())
    _optionLines = State(initialValue: q.options.joined(separator: "\n"))
  }
  private var parent: StudyQuestion? {
    store.learningData.questions.first(where: { $0.id == draft.parentID })
  }
  private var source: ExamSource? { store.data.sources.first(where: { $0.id == draft.sourceID }) }
  private var question: StudyQuestion {
    var q = draft
    let text = AuthoringText.clean(optionLines)
    q.options = text.isEmpty ? [] : text.components(separatedBy: .newlines).map(AuthoringText.clean)
    q.answer = AuthoringText.clean(q.answer)
    if !q.options.isEmpty { q.answer = q.answer.uppercased() }
    q.quality = review
    return q
  }
  private var signature: String { QuestionQuality.digest(question, data: store.learningData) }
  private var findings: [String] {
    QuestionQuality.issues(question, in: store.learningData, checkDuplicates: false)
  }
  private var blinded: Bool { review.blind?.digest == signature }
  private var original: Bool { draft.origin == "原创" }
  private var released: Bool { initial.confirmed || initial.quality?.publishedAt != nil }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(original ? "原创巩固题审核" : "真题录入与审核").font(StudyUI.title)
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          sourceFields
          questionFields
          evidenceFields
          reviewFields
        }.padding(1)
      }
      AuthoringNotice(text: message)
      HStack(spacing: 8) {
        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(released ? "争议下架" : "退回修订") { save(.withdrawn) }
          .disabled(preparingAudio || AuthoringText.clean(issue).isEmpty)
        Spacer()
        Button("保存待审") { save(.draft) }.disabled(preparingAudio)
        Button("审核并发布") { save(.published) }.studyPrimary()
          .disabled(
            preparingAudio || !checked || !blinded || !findings.isEmpty || AuthoringText.clean(reviewer).isEmpty)
      }
    }.padding(24).frame(minWidth: 620, idealWidth: 680, minHeight: 510, idealHeight: 680)
      .studyTheme()
      .onAppear {
        if review.locator.isEmpty {
          review.locator =
            source?.title ?? parent.map { q in
              let name = store.data.exams.first(where: { $0.id == q.examID })?.name ?? "原错题"
              return name + (q.number.isEmpty ? "" : " · 第" + q.number + "题")
            } ?? ""
        }
      }
      .onChange(of: signature) { _, _ in checked = false }
      .sheet(isPresented: $blindOpen) {
        BlindAnswerSheet(
          passage: question.passageBeforeSubmission, prompt: question.prompt, options: question.options,
          audio: preparedAudio?.file ?? question.audioFile.map(store.fileURL), writing: QuestionQuality.writing(question)
        ) {
          answer, reason, solver, unique in
          let ok =
            unique
            && (QuestionQuality.writing(question) || question.accepts(answer))
          if ok {
            review.blind = QualityBlindReview(
              answer: answer, reasoning: reason, solver: solver, digest: signature)
            checked = false
            message = ""
          } else {
            issue = "盲答提出异议 · " + solver + " · " + answer + " · " + reason
            review.blind = nil
            checked = false
            message = issue
            save(.withdrawn, close: false)
          }
        }
      }
      .fileImporter(isPresented: $pickAudio, allowedContentTypes: [.audio]) { result in
        preparingAudio = true
        Task {
          defer { preparingAudio = false }
          do {
            let asset = try await store.prepareAsset(result.get())
            draft.audioFile = asset.key
            preparedAudio = asset
          } catch { message = error.localizedDescription }
        }
      }
  }
  private var sourceFields: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("来源与考点").font(StudyUI.section)
      if let parent {
        Text("关联错题 · " + String(parent.prompt.prefix(120))).font(StudyUI.body)
          .foregroundStyle(StudyUI.secondary).textSelection(.enabled).studyHand()
      }
      AuthoringField("题源") {
        StudySelect(
          "题源", selection: $draft.sourceID,
          options: (original ? [(UUID?.none, "关联原错题")] : [])
            + store.data.sources.map { (Optional($0.id), $0.title) })
      }
      if let source {
        HStack(spacing: 8) {
          if let url = URL(string: source.url),
            ["http", "https"].contains(url.scheme?.lowercased() ?? "")
          {
            Link(destination: url) { Label("打开来源", systemImage: "arrow.up.right") }
              .foregroundStyle(StudyUI.text).studyHand()
          }
          if let file = source.file {
            Button("核对附件") { NSWorkspace.shared.open(store.fileURL(file)) }
          }
        }
      }
      AuthoringField("出处与定位") {
        StudyTextInput("年份、卷别、篇名、题号或原卷照片页码", text: $review.locator)
      }
      if !original {
        AuthoringField("原卷题号或篇名") { StudyTextInput("例如 阅读 A 第 22 题", text: $draft.number) }
      }
      HStack(alignment: .top, spacing: 8) {
        AuthoringField("题型") { StudyTextInput("例如 阅读理解", text: $draft.kind) }
        AuthoringField("目标考点") { StudyTextInput("例如 范围限定", text: $draft.skill) }
      }
      AuthoringField("具体考法") {
        StudyTextInput("说明学生需要作出什么判断", text: $review.method, axis: .vertical).lineLimit(1...3)
      }
    }
  }
  private var questionFields: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("学生题面").font(StudyUI.section)
      AuthoringField(QuestionQuality.listening(question) ? "听力原文（交卷后查看）" : "英文材料或语境") {
        StudyTextInput("输入完整材料", text: $draft.passage, axis: .vertical).lineLimit(2...8)
      }
      AuthoringField(QuestionQuality.listening(question) ? "题干及答前要看的文字信息" : "题干") {
        StudyTextInput("输入题干", text: $draft.prompt, axis: .vertical).lineLimit(2...4)
      }
      AuthoringField("备选项") {
        StudyTextInput("选项分行填写，按 A 至 G 排列。填空题可留空。", text: $optionLines, axis: .vertical).lineLimit(3...8)
      }
      if QuestionQuality.listening(question) {
        Button(preparingAudio ? "正在准备音频…" : draft.audioFile == nil ? "关联听力音频…" : "更换听力音频…") {
          pickAudio = true
        }.disabled(preparingAudio)
      }
    }
  }
  private var evidenceFields: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("答案与依据").font(StudyUI.section)
      AuthoringField(QuestionQuality.writing(question) ? "参考作答与评分要求" : "参考答案") {
        StudyTextInput(
          QuestionQuality.writing(question) ? "输入参考作答" : "填空题的等价写法用 | 分隔", text: $draft.answer,
          axis: .vertical
        ).lineLimit(1...4)
      }
      AuthoringField("解析") {
        StudyTextInput("说明正确答案成立的依据", text: $draft.explanation, axis: .vertical).lineLimit(2...4)
      }
      AuthoringField("核验依据") {
        StudyTextInput(evidenceHint, text: $review.excerpt, axis: .vertical).lineLimit(2...4)
      }
      if question.options.isEmpty && !QuestionQuality.writing(question) {
        AuthoringField("可接受的其他填法") {
          StudyTextInput("说明其他写法是否成立及原因", text: $review.alternatives, axis: .vertical).lineLimit(2...4)
        }
      }
      ForEach(QuestionQuality.choiceNames(question).filter { $0 != question.answer }, id: \.self) {
        letter in
        AuthoringField(letter + " 项排除依据") {
          StudyTextInput(
            "说明这个选项错在哪里",
            text: Binding(
              get: { review.distractors[letter] ?? "" }, set: { review.distractors[letter] = $0 }),
            axis: .vertical
          )
          .lineLimit(1...3)
        }
      }
    }
  }
  private var reviewFields: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("盲答与复核").font(StudyUI.section)
      if !findings.isEmpty {
        DisclosureGroup("待处理的核验项（\(findings.count)）") {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(findings, id: \.self) { Text("· " + $0).font(StudyUI.body) }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      HStack(spacing: 8) {
        Button("独立盲答") {
          message = ""
          blindOpen = true
        }.disabled(question.prompt.isEmpty || question.answer.isEmpty)
        Label(blinded ? "本版本盲答已核对" : "本版本待盲答", systemImage: blinded ? "checkmark.circle" : "clock")
          .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      }
      if blinded, let b = review.blind {
        Text(b.solver + " · " + b.answer + " · " + b.reasoning).font(StudyUI.body).textSelection(.enabled).studyHand()
      }
      AuthoringField("复核人称呼") { StudyTextInput("输入复核人称呼", text: $reviewer) }
      Toggle("已对照来源和依据复核，可以用于学生练习", isOn: $checked)
      if !review.issue.isEmpty { AuthoringNotice(text: "上次记录 · " + review.issue) }
      AuthoringField("争议记录") {
        StudyTextInput("退回或下架时填写原因", text: $issue, axis: .vertical).lineLimit(1...3)
      }
      if !draft.revisions.isEmpty {
        DisclosureGroup("审核记录") {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(draft.revisions.enumerated()), id: \.offset) { _, event in
              Text(event).font(StudyUI.caption).textSelection(.enabled).studyHand()
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }
  private var evidenceHint: String {
    if QuestionQuality.writing(question) { return "本题评分依据及应完成的交际任务" }
    if QuestionQuality.listening(question) { return "音频中的时间点和判断依据" }
    if question.options.isEmpty { return "此空的语法依据或上下文线索" }
    return "逐字摘录材料中支持正确答案的关键一句或短语"
  }
  private func save(_ target: QualityState, close: Bool = true) {
    do {
      var q = question
      switch target {
      case .published:
        guard checked else { return }
        try QuestionQuality.publish(&q, reviewer: reviewer, data: store.learningData)
      case .withdrawn, .returned:
        // Withdraw the version already assigned to students, including its old evidence and attempt links.
        if let current = store.data.questions.first(where: { $0.id == q.id }), current.confirmed {
          q = current
        }
        try QuestionQuality.withdraw(&q, reason: issue)
      case .draft:
        guard !AuthoringText.clean(q.prompt).isEmpty else {
          throw AuthoringFailure("至少填写题干后可保存草稿。")
        }
        if released && q.quality?.state == .published
          && store.data.questions.first(where: { $0.id == q.id })?.confirmed == true
        {
          throw AuthoringFailure("已发布题可审核修订版；若当前题目有问题，请填写原因并先下架。")
        }
        q.quality?.state = .draft
        q.quality?.releasedDigest = nil
        q.confirmed = false
        q.blindAnswer = nil
        q.authorReview = "待人工复核"
      }
      let attachment = preparedAudio?.key == q.audioFile ? preparedAudio : nil
      if store.update(asset: attachment, { AuthoredQuestionChanges.save(q, in: &$0) }) {
        preparedAudio = nil
        if close {
          dismiss()
        } else {
          draft = q
          review = q.quality ?? QuestionQualityRecord()
        }
      }
    } catch { message = error.localizedDescription }
  }
}

private struct BlindAnswerSheet: View {
  @Environment(\.dismiss) private var dismiss
  let passage: String, prompt: String, options: [String]
  let audio: URL?
  let writing: Bool
  var onAnswer: (String, String, String, Bool) -> Void
  @State private var answer = ""
  @State private var reason = ""
  @State private var solver = ""
  @State private var error = ""
  @State private var busy = false
  @State private var player: AVAudioPlayer?
  private var prefs = ModelPrefs()
  private var material: BlindMaterial {
    BlindMaterial(passage: passage, prompt: prompt, options: options)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("独立盲答").font(StudyUI.title)
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let audio {
            Button("播放听力") {
              do {
                player = try AVAudioPlayer(contentsOf: audio)
                player?.play()
              } catch { self.error = error.localizedDescription }
            }
          }
          Text(material.local).font(StudyUI.body).textSelection(.enabled).studyHand()
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).studyPanel()
          if audio == nil && !writing {
            DisclosureGroup("模型审题指令与服务地址") {
              Text(AuthoringModel.blinding + "\n" + prefs.endpoint).font(StudyUI.caption)
                .foregroundStyle(StudyUI.secondary).textSelection(.enabled).studyHand()
            }
            Button("将上方试题发送给模型独立审题") { Task { await run() } }.disabled(
              busy || prefs.endpoint.isEmpty || !material.canSendUnchanged)
            if !material.canSendUnchanged {
              Text("外发脱敏会改变题面，请按上方原文进行人工盲答。").font(StudyUI.caption)
            }
          }
          AuthoringField("独立作答人称呼") { StudyTextInput("输入作答人称呼", text: $solver) }
          AuthoringField("独立作答") {
            StudyTextInput(writing ? "输入独立完成的回答" : "输入独立解出的答案", text: $answer, axis: .vertical)
              .lineLimit(2...6)
          }
          AuthoringField("判断依据") {
            StudyTextInput("如有多解，请列出可行答案与理由", text: $reason, axis: .vertical).lineLimit(2...6)
          }
        }.padding(1)
      }
      AuthoringNotice(text: error)
      HStack(spacing: 8) {
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
        Button("题目有争议") {
          onAnswer(answer, reason, solver, false)
          dismiss()
        }
        .disabled(
          busy || AuthoringText.clean(reason).isEmpty || AuthoringText.clean(solver).isEmpty)
        Spacer()
        if busy { ProgressView().controlSize(.small) }
        Button("提交独立作答") {
          onAnswer(answer, reason, solver, true)
          dismiss()
        }
        .studyPrimary()
        .disabled(
          busy || [answer, reason, solver].contains(where: { AuthoringText.clean($0).isEmpty }))
      }
    }.padding(24).frame(width: 600, height: 580).studyTheme().interactiveDismissDisabled(busy)
      .onDisappear { player?.stop() }
  }
  @MainActor private func run() async {
    guard !busy, material.canSendUnchanged else { return }
    busy = true
    defer { busy = false }
    do {
      let model = try prefs.client()
      try AuthoringUsage.reserve(limit: prefs.limit)
      let output = try await model.call([
        .init(role: "system", content: AuthoringModel.blinding),
        .init(role: "user", content: material.remote),
      ])
      AuthoringUsage.record(tokens: output.tokens)
      let result = try AuthoringModel.parse(output.text, as: AuthoringModel.Blind.self)
      guard !AuthoringText.clean(result.reason).isEmpty else {
        throw AuthoringFailure("模型未提供判断依据，请重试或人工盲答。")
      }
      onAnswer(result.answer, result.reason, "模型 " + model.model, result.unique)
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
}
