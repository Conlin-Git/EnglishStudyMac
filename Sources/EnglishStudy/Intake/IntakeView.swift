import SwiftUI
import UniformTypeIdentifiers

struct IntakeView: View {
  @EnvironmentObject private var store: StudyStore
  @State private var examID: UUID?
  @State private var role = "试卷"
  @State private var creatingExam = false
  @State private var selectedPage: PageAsset?
  @State private var editing: StudyQuestion?
  @State private var importing = false
  @State private var queue: ReviewQueue?
  @State private var working = false
  @State private var notice = ""
  @State private var targeted = false
  let focusExamID: UUID?
  init(focusExamID: UUID? = nil) {
    self.focusExamID = focusExamID
    _examID = State(initialValue: focusExamID)
  }
  let roles = ["试卷", "答题卡", "参考答案", "听力"]
  private var exam: Exam? { store.data.exams.first { $0.id == examID } }
  private var pages: [PageAsset] {
    store.data.pages.filter { $0.examID == examID && $0.role == role }.sorted {
      $0.order < $1.order
    }
  }
  private var questions: [StudyQuestion] {
    store.data.questions.filter { $0.examID == examID && $0.parentID == nil }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 8) {
            Text("试卷导入与校对").font(StudyUI.title)
            Text("把同一场考试的试卷、答题卡和答案放在同一个批次。").foregroundStyle(StudyUI.secondary)
          }
          Spacer()
          Button("新建考试", systemImage: "plus", action: { creatingExam = true }).studyPrimary()
        }
        if !store.data.exams.isEmpty {
          HStack(spacing: 8) {
            StudySelect(
              "考试批次", selection: $examID,
              options: store.data.exams.reversed().map { exam in
                (
                  Optional(exam.id),
                  [exam.name, exam.variant].filter { !$0.isEmpty }.joined(separator: " · ")
                )
              }
            ).frame(maxWidth: 460)
            Spacer()
          }
        }
        if let exam {
          CoveragePanel(exam: exam, openPage: { selectedPage = $0 }, edit: { editing = $0 }).id(
            exam.id)
          StudySegments("材料类型", selection: $role, options: roles.map { ($0, $0) })
          Button {
            importing = true
          } label: {
            VStack(spacing: 8) {
              Image(systemName: role == "听力" ? "waveform" : "square.and.arrow.down").font(
                StudyUI.section)
              Text(working ? "正在处理本地文件…" : "拖入\(role)文件，或点此选择").font(StudyUI.body.weight(.semibold))
              Text(role == "听力" ? "MP3、M4A、WAV 等音频" : "HEIC、JPEG、PNG 或多页 PDF").font(StudyUI.caption)
                .foregroundStyle(StudyUI.secondary)
            }.frame(maxWidth: .infinity, minHeight: 96)
          }.studyCardButton(selected:targeted).disabled(working)
            .dropDestination(for: URL.self) { urls, _ in
              guard !working, !urls.isEmpty else { return false }
              importFiles(urls, exam: exam, role: role)
              return true
            } isTargeted: {
              targeted = $0
            }
          if !notice.isEmpty {
            Text(notice).font(StudyUI.body).foregroundStyle(StudyUI.secondary).textSelection(
              .enabled
            ).studyHand()
          }
          if !pages.isEmpty { pageList }
          Divider()
          HStack(spacing: 8) {
            Text("校对题目").font(StudyUI.section)
            Text("\(questions.filter(\.confirmed).count) 已确认 / \(questions.count) 题").font(
              StudyUI.caption
            )
            .foregroundStyle(StudyUI.secondary)
            Spacer()
            Button("按题号建立草稿", systemImage: "text.viewfinder") { buildDrafts(exam) }
              .disabled(
                working
                  || !store.data.pages.contains {
                    $0.examID == exam.id && $0.role == "试卷" && !$0.text.isEmpty
                  })
            Button("录入一题", systemImage: "square.and.pencil") {
              editing = StudyQuestion(examID: exam.id)
            }
          }
          let pending = questions.filter { !$0.confirmed }
          if !pending.isEmpty {
            Button("逐题核对这批草稿（\(pending.count)）", systemImage: "checklist") {
              queue = ReviewQueue(ids: pending.map(\.id))
            }
          }
          if questions.isEmpty {
            Text("打开试卷页可按识别出的题号建立草稿，也可手工录入。").foregroundStyle(StudyUI.secondary)
          }
          ForEach(questions) { q in
            Button {
              editing = q
            } label: {
              HStack(spacing: 8) {
                Text(q.number.isEmpty ? "待编号" : "第 \(q.number) 题").font(
                  StudyUI.body.weight(.semibold))
                Text(q.prompt).lineLimit(1)
                Spacer()
                Label(
                  q.confirmed ? "已确认" : "待校对",
                  systemImage: q.confirmed ? "checkmark.circle" : "clock"
                ).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                Image(systemName: "chevron.right").foregroundStyle(StudyUI.secondary)
              }.padding(.vertical, 8).contentShape(Rectangle())
            }.studyRowButton()
          }
        } else if store.data.exams.isEmpty {
          ContentUnavailableView(
            "先创建一场考试", systemImage: "doc.on.doc", description: Text("例如“绵阳高三月考”，再分别添加试卷、答题卡和参考答案。"))
        }
      }.padding(24).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
    }
    .studyTheme()
    .onAppear { if exam == nil { examID = store.data.exams.last?.id } }
    .onChange(of: store.data.exams.map(\.id)) { _, _ in
      if exam == nil { examID = store.data.exams.last?.id }
    }
    .onChange(of: focusExamID) { _, id in if let id { examID = id } }
    .onChange(of: examID) { _, _ in notice = "" }
    .fileImporter(
      isPresented: $importing, allowedContentTypes: role == "听力" ? [.audio] : [.image, .pdf],
      allowsMultipleSelection: true
    ) { result in
      if case .success(let urls) = result, let exam { importFiles(urls, exam: exam, role: role) }
      if case .failure(let e) = result, (e as NSError).code != NSUserCancelledError {
        notice = e.localizedDescription
      }
    }
    .sheet(isPresented: $creatingExam) {
      IntakeNewExam { item in
        if store.update({ $0.exams.append(item) }) {
          examID = item.id
          creatingExam = false
        }
      }
    }
    .sheet(item: $selectedPage) { asset in
      IntakePageView(pageID: asset.id)
    }
    .sheet(item: $editing) { q in IntakeQuestionEditor(question: q) }
    .sheet(item: $queue) { q in IntakeReviewQueue(queue: q) }
  }

  private var pageList: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("\(role) · \(pages.count) 页 / 件").font(StudyUI.body.weight(.semibold))
        Spacer()
        if role != "听力", pages.contains(where: { $0.state == "待识别" || $0.state.hasPrefix("失败") }) {
          Button("继续识别待处理页") {
            let ids = pages.filter { $0.state == "待识别" || $0.state.hasPrefix("失败") }.map(\.id)
            working = true
            Task {
              for id in ids { await IntakeJobs.recognize(id, store: store) }
              working = false
            }
          }.disabled(working)
        }
      }
      ForEach(Array(pages.enumerated()), id: \.element.id) { i, item in
        HStack(spacing: 8) {
          Button {
            if role == "听力" {
              NSWorkspace.shared.open(store.fileURL(item.file))
            } else {
              selectedPage = item
            }
          } label: {
            HStack(spacing: 8) {
              Image(systemName: role == "听力" ? "headphones" : "doc.text").foregroundStyle(
                StudyUI.text)
              Text("\(i+1). \(item.name)").lineLimit(1)
              Spacer()
              Text(item.state).foregroundStyle(StudyUI.secondary).font(StudyUI.caption).lineLimit(1)
            }.contentShape(Rectangle())
          }.studyRowButton()
          Button {
            move(item, offset: -1)
          } label: {
            Image(systemName: "chevron.up")
          }.disabled(i == 0).help("向前移")
          Button {
            move(item, offset: 1)
          } label: {
            Image(systemName: "chevron.down")
          }.disabled(i + 1 == pages.count).help("向后移")
        }.padding(8).background(
          StudyUI.surface, in: RoundedRectangle(cornerRadius: 6))
      }
    }
  }

  private func buildDrafts(_ exam: Exam) {
    let pages = store.data.pages.filter { $0.examID == exam.id }.sorted { $0.order < $1.order }
    let drafts = IntakeDrafts.collect(exam: exam, pages: pages, existing: questions)
    if store.update({ $0.questions.append(contentsOf: drafts) }) {
      notice =
        drafts.isEmpty
        ? "没有新的可识别题号。可补充识别文字，或手工录入。" : "已建立 \(drafts.count) 道待核草稿。请逐题对照原图，补全材料、考点与作答后确认。"
    }
  }

  private func move(_ page: PageAsset, offset: Int) {
    var list = pages
    guard let i = list.firstIndex(where: { $0.id == page.id }), list.indices.contains(i + offset)
    else { return }
    list.swapAt(i, i + offset)
    let order = Dictionary(
      uniqueKeysWithValues: list.enumerated().map { ($0.element.id, $0.offset) })
    _ = store.update { data in
      for i in data.pages.indices { if let n = order[data.pages[i].id] { data.pages[i].order = n } }
    }
  }

  private func importFiles(_ urls: [URL], exam: Exam, role: String) {
    guard !working else { return }
    working = true
    notice = ""
    Task { @MainActor in
      var additions: [UUID] = []
      var failed: [String] = []
      var duplicates = 0
      for (offset, url) in urls.enumerated() {
        notice = "正在准备附件 \(offset + 1) / \(urls.count)…"
        do {
          let isAudio = role == "听力"
          let (asset, count) = try await Task.detached(priority: .userInitiated) { [root = store.root] in
            let asset = try PreparedStudyAsset(copying: url, into: root)
            if isAudio {
              let type = (try? asset.file.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension)
              guard type?.conforms(to: .audio) == true else {
                throw IntakeFailure.message("请选择音频文件。")
              }
            }
            return (asset, isAudio ? 1 : try IntakeReader.count(asset.file))
          }.value
          guard store.data.exams.contains(where: { $0.id == exam.id }) else {
            throw IntakeFailure.message("这批试卷已不存在，请重新选择。")
          }
          let relative = asset.key
          var next =
            (store.data.pages.filter { $0.examID == exam.id && $0.role == role }.map(\.order).max()
              ?? -1) + 1
          var new: [PageAsset] = []
          for index in 0..<count {
            if IntakeReader.alreadyImported(
              relative, index: index, examID: exam.id, role: role, pages: store.data.pages)
            {
              duplicates += 1
              continue
            }
            let name = url.lastPathComponent + (count > 1 ? " · p.\(index+1)" : "")
            new.append(
              PageAsset(
                examID: exam.id, role: role, file: relative, name: name, index: index, order: next,
                state: isAudio ? "已导入" : "待识别"))
            next += 1
          }
          guard store.update(asset: asset, { $0.pages.append(contentsOf: new) }) else {
            throw IntakeFailure.message("资料库写入失败。")
          }
          additions += new.map(\.id)
        } catch { failed.append("\(url.lastPathComponent)：\(error.localizedDescription)") }
      }
      if role != "听力" { for id in additions { await IntakeJobs.recognize(id, store: store) } }
      notice = (["已加入 \(additions.count) 页 / 件，跳过重复 \(duplicates) 页 / 件。"] + failed).joined(
        separator: "\n")
      working = false
    }
  }
}

struct IntakeNewExam: View {
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var variant = ""
  @State private var date = Date()
  @State private var score = ScoreInput(nil)
  @State private var error = ""
  var withTotal = false
  var save: (Exam) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(withTotal ? "记下最近一次成绩" : "新建考试批次").font(StudyUI.section)
      StudyTextInput("考试名称，如绵阳高三月考", text: $name)
      if !withTotal { StudyTextInput("卷别或班级（选填）", text: $variant) }
      HStack(spacing: 8) {
        Text("考试日期").font(StudyUI.body)
        DatePicker("考试日期", selection: $date, displayedComponents: .date)
          .datePickerStyle(.field)
          .labelsHidden()
          .fixedSize()
          .studyDateInput()
      }
      if withTotal {
        HStack {
          StudyTextInput("卷面实得", text: $score.earned).accessibilityLabel("卷面实得")
          Text("／")
          StudyTextInput("本卷满分", text: $score.maximum).accessibilityLabel("本卷满分")
        }
        StudyTextInput("成绩出处，如老师批改的答题卡", text: $score.source)
        Text("按这次考试的实际满分填写。保存后可以补录分项或添加原卷。")
          .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
        if !error.isEmpty { Text(error).font(StudyUI.body.weight(.semibold)) }
      }
      HStack(spacing: 8) {
        Spacer()
        Button("取消") { dismiss() }
        Button(withTotal ? "保存成绩" : "创建") {
          do {
            let entry = withTotal ? try score.validated() : nil
            save(Exam(name: name.trimmingCharacters(in: .whitespacesAndNewlines), date: date,
                      variant: variant, score: entry))
          } catch { self.error = error.localizedDescription }
        }.studyPrimary().keyboardShortcut(.defaultAction).disabled(
          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(24).frame(width: 420).studyTheme()
  }
}

@MainActor enum IntakeJobs {
  private static var active: Set<UUID> = []
  static func recognize(_ id: UUID, store: StudyStore, mode: IntakeReader.OCRMode = .page) async {
    guard let page = store.data.pages.first(where: { $0.id == id }), !active.contains(id) else {
      return
    }
    active.insert(id)
    defer { active.remove(id) }
    let url = store.fileURL(page.file)
    let outcome = await Task.detached(priority: .utility) { () -> (String?, String) in
      do {
        let result = try IntakeReader.recognition(url, index: page.index, mode: mode)
        return (result.text, result.state)
      } catch { return (nil, "失败 · " + error.localizedDescription) }
    }.value
    _ = store.update { d in
      guard let i = d.pages.firstIndex(where: { $0.id == id }), d.pages[i].text == page.text else {
        return
      }
      if let e = d.exams.firstIndex(where: { $0.id == page.examID }) {
        d.exams[e].checkedMaterialPageIDs?.removeAll { $0 == id }
      }
      if let text = outcome.0, !text.isEmpty { d.pages[i].text = text }
      d.pages[i].state = outcome.1
    }
  }
}

private struct ReviewQueue: Identifiable {
  let id = UUID()
  var ids: [UUID]
}

private struct IntakeReviewQueue: View {
  let queue: ReviewQueue
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  @State private var index = 0
  var body: some View {
    if queue.ids.indices.contains(index),
      let q = store.data.questions.first(where: { $0.id == queue.ids[index] })
    {
      IntakeQuestionEditor(question: q, position: "逐题核对 · \(index+1) / \(queue.ids.count)") {
        if index + 1 < queue.ids.count { index += 1 } else { dismiss() }
      }.id(q.id)
    } else {
      Text("这批草稿已处理。").padding(24).studyTheme().onAppear { dismiss() }
    }
  }
}
