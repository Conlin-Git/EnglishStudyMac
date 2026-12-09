import AVKit
import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var store: StudyStore
    @State private var filter = "已确认错题"
    @State private var search = ""
    @State private var selected: UUID?
    @State private var editing: StudyQuestion?
    @State private var preview: PageAsset?
    private let filters = ["已确认错题", "待核对", "全部原题"]

    private var questions: [StudyQuestion] {
        store.data.questions.filter { q in
            guard q.parentID == nil, q.origin == "试卷" || q.origin == "真题" else { return false }
            if filter == "已确认错题" && !q.isMistake { return false }
            if filter == "待核对" && q.confirmed && !q.answer.isEmpty { return false }
            let exam = store.data.exams.first(where: { $0.id == q.examID })?.name ?? ""
            return search.isEmpty
                || [exam, q.number, q.skill, q.kind, q.cause, q.prompt].contains {
                    $0.localizedCaseInsensitiveContains(search)
                }
        }.sorted { $0.correctedAt > $1.correctedAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("错题库").font(StudyUI.title)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    StudySegments("筛选", selection: $filter, options: filters.map { ($0, $0) }).fixedSize()
                    StudyTextInput("搜索试卷、题号或考点", text: $search).frame(minWidth: 170)
                }
                VStack(alignment: .leading, spacing: 8) {
                    StudySegments("筛选", selection: $filter, options: filters.map { ($0, $0) })
                    StudyTextInput("搜索试卷、题号或考点", text: $search)
                }
            }
            if questions.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "这里还没有匹配的原题" : "没有找到匹配的题目", systemImage: "books.vertical",
                    description: Text(search.isEmpty ? "在试卷导入页核对题号和答案后，已确认的错题会出现在这里。" : "试试考点、题号或试卷名。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LearningBrowser(
                    title: "选择原题", items: questions, selection: $selected,
                    name: { q in
                        examName(q) + " · 第 " + q.number + " 题 · " + q.kind
                    }
                ) { q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text((q.number.isEmpty ? "" : "第 " + q.number + " 题 · ") + q.kind).font(
                            StudyUI.body.weight(.semibold))
                        Text(q.skill.isEmpty ? q.prompt : q.skill).font(StudyUI.body).lineLimit(2)
                        Text(examName(q)).font(StudyUI.caption).foregroundStyle(StudyUI.secondary).lineLimit(2)
                    }
                } detail: { q in
                    detail(q)
                }
            }
        }.padding(24)
            .sheet(item: $editing) { q in LearningEditView(question: q).environmentObject(store) }
            .sheet(item: $preview) { page in LearningPageView(url: store.fileURL(page.file), page: page) }
    }

    private func examName(_ q: StudyQuestion) -> String {
        store.data.exams.first { $0.id == q.examID }?.name ?? q.origin
    }
    private func detail(_ q: StudyQuestion) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(q.kind + (q.number.isEmpty ? "" : " · 第 " + q.number + " 题")).font(StudyUI.section)
                    Spacer()
                    if q.parentID == nil && (q.origin == "试卷" || q.examID != nil || !q.studentAnswer.isEmpty) {
                        Button("校对与订正") { editing = q }
                    } else {
                        Text("请在真题来源中校对").foregroundStyle(StudyUI.secondary)
                    }
                }
                Text(examName(q)).foregroundStyle(StudyUI.secondary)
                if !q.passage.isEmpty { Text(q.passage).studyReading().textSelection(.enabled).studyHand() }
                Text(q.prompt).studyReading(emphasized:true).textSelection(.enabled).studyHand()
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, t in Text(optionLabel(i) + ". " + t).studyReading().textSelection(.enabled).studyHand() }
                Divider()
                LabeledContent("学生原答"){Text(q.studentAnswer.isEmpty ? "未登记" : q.studentAnswer).textSelection(.enabled).studyHand()}
                LabeledContent("参考答案"){Text(q.answer.isEmpty ? "待补充" : q.answer).textSelection(.enabled).studyHand()}
                if !q.explanation.isEmpty { Text(q.explanation).textSelection(.enabled).studyHand() }
                LabeledContent("考点", value: q.skill.isEmpty ? "待标注" : q.skill)
                if !q.cause.isEmpty { LabeledContent(q.causeConfirmed == true ? "已核对错因" : "待核解释", value: q.cause) }
                if let current = store.learningData.questions.first(where: { $0.id == q.id }), current.isMistake {
                    let s = StudyPlanner.status(for: current, in: store.learningData)
                    LabeledContent(
                        "复习", value: s.mastered ? "暂时掌握" : "下次 " + s.due.formatted(date: .abbreviated, time: .omitted))
                }
                let pages = store.data.pages.filter { q.pageIDs.contains($0.id) }
                if !pages.isEmpty {
                    Text("原图与答案依据").font(StudyUI.body.weight(.semibold))
                    ForEach(pages) { page in
                        Button {
                            preview = page
                        } label: {
                            Label(
                                page.role + " · " + page.name + " · 第 " + String(page.index + 1) + " 页",
                                systemImage: "doc.viewfinder")
                        }
                    }
                }
                if let audio = q.audioFile { LearningAudioView(url: store.fileURL(audio)) }
                let history = store.data.attempts.filter { $0.parentID == q.id }.sorted { $0.date > $1.date }
                if !history.isEmpty {
                    Divider()
                    Text("练习记录").font(StudyUI.body.weight(.semibold))
                    ForEach(history) { a in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(
                                a.date.formatted(date: .abbreviated, time: .shortened) + " · "
                                    + (a.isTransfer ? "变式或真题" : "原题") + " · " + a.mode
                            ).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                            Text(
                                a.response + "　" + (a.correct ? "答对" : "答错") + (a.guessed ? " · 猜答" : "")
                                    + (a.hinted ? " · 看过提示" : ""))
                        }
                    }
                }
                if !q.revisions.isEmpty {
                    DisclosureGroup("更正记录（" + String(q.revisions.count) + "）") {
                        VStack(alignment: .leading) {
                            ForEach(Array(q.revisions.enumerated()), id: \.offset) { _, r in
                                Text(r).font(StudyUI.caption).textSelection(.enabled).studyHand()
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .bottom], 16)
        }.frame(maxWidth: .infinity)
    }
}

func optionLabel(_ index: Int) -> String {
    if index < 26, let scalar = UnicodeScalar(65 + index) { return String(scalar) }
    return String(index + 1)
}

struct LearningEditView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @State var question: StudyQuestion
    @State private var note = ""
    @State private var message = ""
    @State private var attach = false
    @State private var preparedAudio: PreparedStudyAsset?
    @State private var preparingAudio = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("校对与订正").font(StudyUI.section)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("考点").font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.bottom, -8)
                    StudyTextInput("考点", text: $question.skill)
                    Text("错因或待核解释").font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.bottom, -8)
                    StudyTextInput("错因或待核解释", text: $question.cause, axis: .vertical)
                        .onChange(of: question.cause) { _, _ in question.causeConfirmed = false }
                    Toggle(
                        "学生或老师已核对这条原因",
                        isOn: Binding(get: { question.causeConfirmed == true }, set: { question.causeConfirmed = $0 })
                    ).disabled(question.cause.isEmpty)
                    Text("学生原答").font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.bottom, -8)
                    StudyTextInput("学生原答", text: $question.studentAnswer, axis: .vertical)
                    Text("参考答案").font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.bottom, -8)
                    StudyTextInput("参考答案", text: $question.answer, axis: .vertical)
                    Text("答案依据 / 老师反馈").font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.bottom, -8)
                    StudyTextInput("答案依据 / 老师反馈", text: $question.explanation, axis: .vertical)
                    StudySelect(
                        "原卷判定", selection: $question.manualWrong,
                        options: [(nil as Bool?, "按参考答案比对"), (true, "老师判定有误"), (false, "老师判定正确")])
                    Toggle("已核对原题与答案", isOn: $question.confirmed)
                    Text("本次更正依据").font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.bottom, -8)
                    StudyTextInput("本次更正依据", text: $note)
                    if StudyPlanner.isListening(question) {
                        Button(preparingAudio ? "正在准备音频…" : question.audioFile == nil ? "关联听力音频…" : "更换听力音频…") {
                            attach = true
                        }.disabled(preparingAudio)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !message.isEmpty { Text(message).foregroundStyle(StudyUI.text) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { save() }.studyPrimary().keyboardShortcut(.defaultAction).disabled(preparingAudio)
            }
        }.padding(24).frame(
            minWidth: 420, idealWidth: 540, maxWidth: 620, minHeight: 380, idealHeight: 550, maxHeight: 700
        ).studyTheme()
            .fileImporter(isPresented: $attach, allowedContentTypes: [.audio]) { result in
                preparingAudio = true
                Task {
                    defer { preparingAudio = false }
                    do {
                        let asset = try await store.prepareAsset(result.get())
                        question.audioFile = asset.key
                        preparedAudio = asset
                    } catch { message = error.localizedDescription }
                }
            }
    }
    private func save() {
        if question.confirmed && question.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message = "请补充参考答案，或取消“已核对”以保存待核记录。"
            return
        }
        guard let old = store.data.questions.first(where: { $0.id == question.id }) else {
            message = "题目已不存在。"
            return
        }
        if old != question {
            let details = [
                "学生原答 " + old.studentAnswer + " → " + question.studentAnswer,
                "参考答案 " + old.answer + " → " + question.answer,
            ]
            question.revisions.append(
                Date().formatted(date: .abbreviated, time: .shortened) + "　" + details.joined(separator: "；")
                    + (note.isEmpty ? "" : "。依据 " + note))
        }
        if store.update(asset: preparedAudio, { d in
            guard let i = d.questions.firstIndex(where: { $0.id == question.id }) else { return }
            d.questions[i] = question
        }) {
            dismiss()
        }
    }
}

struct LearningPageView: View {
    let url: URL
    let page: PageAsset
    @Environment(\.dismiss) private var dismiss
    @State private var actualSize = false
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(page.role + " · " + page.name).font(StudyUI.body.weight(.semibold))
                Spacer()
                if url.pathExtension.lowercased() != "pdf" {
                    StudySegments("图像大小", selection: $actualSize, options: [(false, "适应窗口"), (true, "实际大小")])
                }
                Button("关闭") { dismiss() }
            }
            if url.pathExtension.lowercased() == "pdf" {
                LearningPDF(url: url, index: page.index).id(url).studyHand()
            } else if let image = NSImage(contentsOf: url) {
                if actualSize {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image).resizable().frame(width: image.size.width, height: image.size.height)
                    }
                } else {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text("无法读取这张原图。请从完整备份恢复，或在「试卷与答题卡」重新导入原件。")
            }
        }.padding(24).frame(
            minWidth: 420, idealWidth: 720, maxWidth: 960, minHeight: 350, idealHeight: 550, maxHeight: 850
        ).studyTheme()
    }
}

private struct LearningPDF: View {
    let url: URL
    let index: Int
    @State private var document: PDFDocument?
    @State private var loaded = false

    var body: some View {
        Group {
            if let document, !document.isLocked {
                if (0..<document.pageCount).contains(index), let page = document.page(at: index) {
                    Page(document: document, page: page).id(index)
                } else {
                    Text("关联的页码超出这份 PDF 的范围。请在「试卷与答题卡」核对原件，再关联正确的页。")
                }
            } else if loaded {
                Text("无法读取 PDF 原页。请从完整备份恢复，或在「试卷与答题卡」重新导入可打开的原件。")
            } else {
                ProgressView()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            document = PDFDocument(url: url)
            loaded = true
        }
    }

    private struct Page: NSViewRepresentable {
        let document: PDFDocument
        let page: PDFPage
        func makeNSView(context: Context) -> PDFView {
            let view = PDFView()
            view.autoScales = true
            view.backgroundColor = NSColor(StudyUI.background)
            view.document = document
            view.go(to: page)
            return view
        }
        func updateNSView(_ view: PDFView, context: Context) {}
    }
}

struct LearningAudioView: View {
    let url: URL
    var onPlaybackStarted: (() -> Void)? = nil

    static func readable(_ url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url) else { return false }
        return file.length > 0
    }
    @State private var player: AVAudioPlayer?
    @State private var error = ""
    var body: some View {
        HStack {
            Button {
                do {
                    player = try AVAudioPlayer(contentsOf: url)
                    if player?.play() == true {
                        error = ""
                        onPlaybackStarted?()
                    } else { error = "无法播放该音频" }
                } catch { self.error = error.localizedDescription }
            } label: {
                Label("播放听力", systemImage: "play.circle")
            }
            Button("停止") { player?.stop() }.disabled(player == nil)
            if !error.isEmpty { Text(error).font(StudyUI.caption) }
        }.onDisappear { player?.stop() }
    }
}
