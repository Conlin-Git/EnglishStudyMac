import CoreText
import PDFKit
import SwiftUI

struct PracticeView: View {
    var focusID: UUID? = nil
    let shortPractice: ShortPractice?
    @State private var openedShort = false
    @State private var topicDisclosed = false
    @State private var uncued = false
    @State private var presentation = UUID()
    init(focusID: UUID? = nil, shortPractice: ShortPractice? = nil) {
        self.focusID = focusID
        self.shortPractice = shortPractice
    }

    @EnvironmentObject private var store: StudyStore
    @State private var session: [PlannedExercise] = []
    @State private var position = 0
    @State private var active = false
    @State private var paper: UUID?
    @State private var confirmedPaperQuestion: UUID?
    @State private var showShelf = false
    @State private var chooseExtra = false
    @State private var response = ""
    @State private var heardAudio = false
    @State private var guessed = false
    @State private var hinted = false
    @State private var grading = false
    @State private var feedback: Attempt?
    @State private var editingCorrection: Attempt?
    @State private var localMessage = ""
    @State private var disputed: StudyQuestion?
    @State private var disputeReason = ""
    private var plan: [PlannedExercise] { StudyPlanner.makePlan(store.learningData, focusID: focusID) }
    private var current: PlannedExercise? { session.indices.contains(position) ? session[position] : nil }
    private var checkItems: [PlannedExercise] {
        UncuedCheck.plan(in: store.learningData, history: store.data)
    }
    private var answeredToday: Int {
        store.data.attempts.filter { Calendar.current.isDateInToday($0.date) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(focusID == nil ? "今日练习" : "薄弱考点专项").font(StudyUI.title)
                Spacer()
                if !active { PracticeCorrectionShelf() }
                if !(active && uncued) {
                    Button("自选复测") { chooseExtra = true }.disabled(
                        !store.learningData.questions.contains(where: { $0.isMistake }))
                    Button {
                        showShelf = true
                    } label: {
                        Label("纸上回录", systemImage: "doc.plaintext")
                    }
                }
            }
            if active, let item = current {
                HStack {
                    Text((uncued ? UncuedCheck.mode : (paper == nil ? "本组练习" : "纸上回录")) + "　" + String(position + 1) + " / " + String(session.count))
                        .font(StudyUI.body.weight(.semibold))
                    Spacer()
                    Button("返回安排") {
                        active = false
                        paper = nil
                    }
                }
                ProgressView(value: Double(position), total: Double(max(session.count, 1))).tint(StudyUI.text)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            if !uncued || feedback != nil {
                                Text(item.question.kind).font(StudyUI.body.weight(.semibold))
                                Text(paper != nil ? "纸上练习" : (item.question.id == item.root.id ? "原题重做" : (item.fresh ? "新材料" : "练过的材料")))
                                    .foregroundStyle(StudyUI.secondary)
                            }
                            Spacer()
                            if !uncued || feedback != nil {
                                Text(item.question.origin).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                            }
                            Button("题目有疑问") {
                                disputeReason = ""
                                disputed = item.question
                            }.studySecondary()
                        }
                        if StudyPlanner.isListening(item.question), let file = item.question.audioFile {
                            LearningAudioView(url: store.fileURL(file)) { heardAudio = true }.id(item.id)
                            if feedback == nil {
                                if paper == nil {
                                    Text("先播放本题音频，再提交作答。").font(StudyUI.caption)
                                } else {
                                    Toggle("做这道纸上题时已听过配套音频", isOn: $heardAudio)
                                }
                            }
                        }
                        if !item.question.passageBeforeSubmission.isEmpty {
                            Text(item.question.passageBeforeSubmission).studyReading().fixedSize(
                                horizontal: false, vertical: true
                            ).textSelection(.enabled).studyHand()
                        }
                        Text(item.question.prompt).studyReading(emphasized:true).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled).studyHand()
                        if item.needsPaperComparison && feedback == nil {
                            VStack(alignment:.leading, spacing:8) {
                                Text("请对照旧纸卷").font(StudyUI.body.weight(.semibold))
                                Text("这张练习单没有保存发卷时的题面版本。请逐项对照材料、题干及选项顺序，相符后按当前已核答案回录。")
                                Toggle("已核对本题与旧纸卷一致", isOn:Binding(
                                    get:{ confirmedPaperQuestion == item.id },
                                    set:{ confirmedPaperQuestion = $0 ? item.id : nil }
                                )).disabled(grading)
                                Button("跳过此题，暂不回录") {
                                    if position + 1 < session.count {
                                        next()
                                    } else {
                                        active = false
                                        paper = nil
                                        clear()
                                        showShelf = true
                                    }
                                }
                            }.studyPanel()
                        }
                        responseEditor(item)
                        if let f = feedback {
                            Divider()
                            Label(
                                f.feedbackTitle(for: item.question),
                                systemImage: f.correct ? "checkmark.circle.fill" : "arrow.uturn.backward.circle"
                            ).font(StudyUI.body.weight(.semibold)).foregroundStyle(StudyUI.text)
                            Text("我的作答　" + PracticeCorrection.answer(f.response, for: item.question))
                                .textSelection(.enabled).studyHand()
                            Text("参考答案　" + PracticeCorrection.answer(item.question.answer, for: item.question))
                                .textSelection(.enabled).studyHand()
                            if StudyPlanner.isListening(item.question), !item.question.passage.isEmpty {
                                Text("听力原文").font(StudyUI.body.weight(.semibold))
                                Text(item.question.passage).studyReading().textSelection(.enabled)
                            }
                            if !item.question.explanation.isEmpty {
                                Text(item.question.explanation).textSelection(.enabled).studyHand()
                            }
                            if let source = store.data.sources.first(where: { $0.id == item.question.sourceID }) {
                                if let url = URL(string: source.url),
                                    ["https", "http"].contains(url.scheme?.lowercased() ?? "")
                                {
                                    Link("真题参照　" + source.title, destination: url).underline().foregroundStyle(
                                        StudyUI.text
                                    ).studyHand()
                                } else {
                                    Text("真题参照　" + source.title)
                                }
                            }
                            if item.question.id != item.root.id {
                                Text("对应错题　" + rootName(item.root)).font(StudyUI.body).foregroundStyle(
                                    StudyUI.secondary)
                            }
                            if uncued {
                                Text("本题考点　" + item.question.skill).font(StudyUI.body.weight(.semibold))
                            }
                            if topicDisclosed {
                                Text("本次练习已知考点，成绩只反映这组题的表现。")
                                    .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                            }
                            if f.needsCorrection {
                                Button(store.data.attempts.first(where: { $0.id == f.id })?.reflection == nil
                                    ? "写一句订正" : "查看我的订正") { editingCorrection = f }
                                Text("也可以先口头说说，再到订正本补写。").font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                            }
                            Button(position + 1 == session.count ? "完成本组" : "下一题") { next() }.studyPrimary()
                        } else if grading {
                            Text("请核对写作作答").font(StudyUI.body.weight(.semibold))
                            Text("参考答案 / 评分依据　" + item.question.answer)
                            if !item.question.explanation.isEmpty { Text(item.question.explanation) }
                            HStack {
                                Button("仍需巩固") { submit(item, manual: false) }
                                Button("达到要求") { submit(item, manual: true) }.studyPrimary()
                            }
                        } else {
                            HStack {
                                Toggle("猜答", isOn: $guessed)
                                if paper != nil {
                                    Toggle("纸上看过提示", isOn: $hinted)
                                } else if uncued {
                                    Button("以前见过，跳过此题") { next() }
                                } else if !hinted {
                                    Button("显示考点提示") { hinted = true }
                                }
                            }
                            if hinted {
                                Text("考点提示　" + (item.root.skill.isEmpty ? item.root.kind : item.root.skill))
                                    .foregroundStyle(StudyUI.secondary)
                            }
                            Button(StudyPlanner.isWriting(item.question) ? "交给家长或老师核对" : "提交答案") {
                                if StudyPlanner.isWriting(item.question) {
                                    grading = true
                                } else {
                                    submit(item, manual: nil)
                                }
                            }.studyPrimary().disabled(
                                response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (StudyPlanner.isListening(item.question) && !heardAudio) || !item.canSubmit(confirmedPaperQuestion:confirmedPaperQuestion))
                        }
                    }.padding(16).frame(maxWidth: 830, alignment: .leading)
                }.frame(maxWidth: .infinity)
            } else if active {
                ContentUnavailableView(uncued ? "本次小测已结束" : "本组已完成", systemImage: "checkmark.seal", description: Text(uncued ? "已提交的作答可在练习周报中查看。跳过的题目不计成绩。" : "本次作答已保存，可以在周报中查看。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("返回今日安排") {
                    active = false
                    paper = nil
                }
            } else {
                Text(Date().formatted(date: .complete, time: .omitted) + "　·　今天已完成 " + String(answeredToday) + " 道")
                    .foregroundStyle(StudyUI.secondary)
                if focusID == nil {
                    let count = checkItems.count
                    VStack(alignment: .leading, spacing: 6) {
                        Text(UncuedCheck.mode).font(StudyUI.section)
                        if count > 0 {
                            Text("独立完成阅读或填空，提交后再看考点和解析。遇到以前见过的材料可以跳过。")
                            Button("开始小测（" + String(count) + " 题）") {
                                let items = checkItems
                                if !items.isEmpty { begin(items, paper: nil, uncued: true) }
                            }.studySecondary()
                        } else {
                            Text(answeredToday >= StudyPlanner.dailyLimit ? "今日题量已完成，改天再测。"
                                 : "本次暂无可用材料。部分新题会留到延迟复测。可先回看订正，或在「真题与出题」补充已审核的同考点阅读或填空题。")
                                .foregroundStyle(StudyUI.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).studyPanel()
                }
                if plan.isEmpty {
                    ContentUnavailableView(
                        focusID == nil ? "今天没有待做的题目" : "该考点今天可用的题已完成", systemImage: "calendar.badge.checkmark",
                        description: Text(focusID == nil ? "核对原卷错题后即可开始。已复习的考点会按复习日期再次出现。" : "可以在出题与审核中为这个考点补充一份新材料。")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(focusID == nil ? "今日安排" : "专项练习单").font(StudyUI.section).padding(.top, 8)
                            ForEach(plan) { item in
                                HStack(spacing: 8) {
                                    Image(
                                        systemName: item.id == item.root.id
                                            ? "arrow.counterclockwise" : "text.book.closed"
                                    )
                                    .foregroundStyle(StudyUI.text)
                                    VStack(alignment: .leading) {
                                        Text(item.root.skill.isEmpty ? item.root.kind : item.root.skill).font(
                                            StudyUI.body.weight(.semibold))
                                        Text(rootName(item.root)).font(StudyUI.caption).foregroundStyle(
                                            StudyUI.secondary)
                                    }
                                    Spacer()
                                    Text(item.id == item.root.id ? "原题重做" : item.question.origin + "巩固")
                                        .foregroundStyle(StudyUI.secondary)
                                }.padding(.vertical, 5)
                                Divider()
                            }
                            HStack {
                                Button("开始这组练习") { begin(plan, paper: nil) }.studyPrimary()
                                Button {
                                    printSet(plan)
                                } label: {
                                    Label("打印练习…", systemImage: "printer")
                                }
                            }.padding(.top, 5)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }.padding(24)
            .onAppear {
                guard !openedShort, let shortPractice else { return }
                openedShort = true
                let allowed = Set(StudyPlanner.makePlan(store.learningData).map(\.id))
                let available = shortPractice.items.filter { allowed.contains($0.id) && StudyPlanner.available($0, in:store.learningData) }
                if !available.isEmpty { begin(available, paper:nil, topicDisclosed:shortPractice.skill != nil) }
            }
            .onChange(of: focusID) { _, _ in
                active = false
                session = []
                paper = nil
                clear()
            }
            .sheet(item: $editingCorrection) { attempt in
                PracticeCorrectionEditor(attemptID: attempt.id)
            }
            .sheet(item: $disputed) { q in
                VStack(alignment: .leading, spacing: 8) {
                    Text("记录题目疑问").font(StudyUI.section)
                    ScrollView {
                        Text(q.prompt).frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                            horizontal: false, vertical: true)
                    }.frame(maxHeight: 120)
                    Text("记录后暂停这道题的练习与统计，供核对人查原文和参考答案。")
                    StudyTextInput("哪一处题面、答案或解析需要核对？", text: $disputeReason, axis: .vertical).lineLimit(2...5)
                    HStack {
                        Spacer()
                        Button("取消") { disputed = nil }
                        Button("记录并暂停") { flag(q) }.studyPrimary().disabled(
                            disputeReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding(24).frame(minWidth: 390, idealWidth: 470, maxWidth: 580).studyTheme()
            }
            .sheet(isPresented: $chooseExtra) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("自选复测").font(StudyUI.section)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(store.learningData.questions.filter(\.isMistake)) { root in
                                let extra = StudyPlanner.extraExercise(for: root, in: store.learningData)
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(root.skill.isEmpty ? root.kind : root.skill).font(
                                            StudyUI.body.weight(.semibold))
                                        Text(rootName(root)).foregroundStyle(StudyUI.secondary)
                                    }
                                    Spacer()
                                    Button("开始复测") {
                                        if let extra {
                                            chooseExtra = false
                                            begin([extra], paper: nil)
                                        }
                                    }.disabled(extra == nil)
                                }.studyPanel()
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("关闭") { chooseExtra = false }
                    }
                }.padding(24).frame(
                    minWidth: 400, idealWidth: 520, maxWidth: 660, minHeight: 350, idealHeight: 440, maxHeight: 650
                ).studyTheme()
            }
            .sheet(isPresented: $showShelf) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("纸上练习单").font(StudyUI.section)
                    if store.data.paperSheets.isEmpty {
                        Text("在今日安排中打印练习后，这里会保留同一组题目供回录。").foregroundStyle(StudyUI.secondary)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(store.data.paperSheets.sorted { $0.created > $1.created }) { sheet in
                                    let remaining = resolve(sheet)
                                    VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text("练习单 " + String(sheet.id.uuidString.prefix(6)))
                                            Text(sheet.created.formatted(date: .abbreviated, time: .shortened)).font(
                                                StudyUI.caption
                                            )
                                            .foregroundStyle(StudyUI.secondary)
                                        }
                                        Spacer()
                                        if sheet.pendingPrint == true {
                                            Text("待确认打印").foregroundStyle(StudyUI.secondary)
                                            Button("确认已打印") {
                                                do { try store.confirmPaperPrint(sheet.id) }
                                                catch { store.notice = error.localizedDescription }
                                            }
                                            Button("丢弃") {
                                                do { try store.discardPendingPrint(sheet.id) }
                                                catch { store.notice = error.localizedDescription }
                                            }
                                        } else {
                                            Text("可回录 " + String(remaining.count) + " / " + String(sheet.entries.count))
                                                .help("已回录、已修订、待复核及旧版印有听力原文的题目会跳过。")
                                            Button("回录") {
                                                showShelf = false
                                                begin(remaining, paper: sheet.id)
                                            }.disabled(remaining.isEmpty)
                                        }
                                    }
                                    ForEach(sheet.audioTracks(for: remaining)) { track in
                                        HStack {
                                            Text("纸单第 " + String(track.number) + " 题")
                                            LearningAudioView(url: store.fileURL(track.file))
                                        }
                                    }
                                    }.studyPanel()
                                }
                            }
                        }
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        Button("关闭") { showShelf = false }
                    }
                }.padding(24).frame(
                    minWidth: 400, idealWidth: 520, maxWidth: 660, minHeight: 350, idealHeight: 440, maxHeight: 650
                ).studyTheme()
            }
            .alert("练习记录", isPresented: Binding(get: { !localMessage.isEmpty }, set: { if !$0 { localMessage = "" } }))
        {
            Button("好") { localMessage = "" }
        } message: {
            Text(localMessage)
        }
    }

    @ViewBuilder private func responseEditor(_ item: PlannedExercise) -> some View {
        if item.question.options.isEmpty {
            StudyTextInput(paper == nil ? "在此填写答案" : "录入纸上的答案", text: $response, axis: .vertical).lineLimit(
                StudyPlanner.isWriting(item.question) ? 5...12 : 1...4
            ).disabled(feedback != nil || grading)
        } else {
            ForEach(Array(item.question.options.enumerated()), id: \.offset) { i, t in
                Button {
                    response = optionLabel(i)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: response == optionLabel(i) ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(StudyUI.text)
                        Text(optionLabel(i) + ".  " + t).studyReading().multilineTextAlignment(.leading).fixedSize(
                            horizontal: false, vertical: true)
                        Spacer()
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.studyRowButton(selected: response == optionLabel(i)).disabled(
                    feedback != nil || grading)
            }
        }
    }
    private func rootName(_ q: StudyQuestion) -> String {
        let exam = store.data.exams.first { $0.id == q.examID }?.name ?? q.origin
        return exam + " · " + (q.number.isEmpty ? q.kind : "第 " + q.number + " 题")
    }
    private func clear() {
        confirmedPaperQuestion = nil
        heardAudio = false
        response = ""
        guessed = false
        hinted = false
        grading = false
        feedback = nil
    }
    private func begin(_ items: [PlannedExercise], paper: UUID?, topicDisclosed: Bool = false, uncued: Bool = false) {
        guard let first = items.first, open(first, uncued: uncued, sheet: paper) else { return }
        self.topicDisclosed = topicDisclosed || focusID != nil
        self.uncued = uncued
        session = items
        position = 0
        active = true
        self.paper = paper
        clear()
    }
    private func audioAvailable(_ item: PlannedExercise) -> Bool {
        guard StudyPlanner.isListening(item.question) else { return true }
        guard let file = item.question.audioFile, LearningAudioView.readable(store.fileURL(file)) else {
            localMessage = "本题缺少可播放的音频。请在「试卷与答题卡」或出题审核页补齐原音后再练习。"
            return false
        }
        return true
    }

    private func open(_ item: PlannedExercise, uncued: Bool, sheet: UUID?) -> Bool {
        guard audioAvailable(item) else { return false }
        if sheet != nil {
            guard StudyPlanner.available(item, in: store.learningData) else {
                localMessage = "这道题已变更，请重新打开练习单。"
                return false
            }
            return true
        }
        let viewID = UUID()
        var opened = false
        guard StudyPlanner.available(item, in: store.learningData),
              store.update({ data in opened = UncuedCheck.open(item, viewID: viewID, uncued: uncued, in: &data) }),
              opened else {
            localMessage = "这道题已变更或材料已见，请返回今日安排重新选题。"
            return false
        }
        presentation = viewID
        return true
    }
    private func next() {
        let upcoming = position + 1
        if session.indices.contains(upcoming), !open(session[upcoming], uncued: uncued, sheet: paper) {
            active = false
            clear()
            return
        }
        position = upcoming
        clear()
    }

    private func flag(_ selected: StudyQuestion) {
        var q = store.data.questions.first(where: { $0.id == selected.id }) ?? selected
        do {
            if QuestionQuality.needsReview(q) {
                try QuestionQuality.withdraw(&q, reason: disputeReason)
            } else {
                q.confirmed = false
                q.revisions.append("学生反馈待核：" + disputeReason)
            }
            if store.update({ d in AuthoredQuestionChanges.save(q, in: &d) }) {
                disputed = nil
                active = false
                session = []
                paper = nil
                clear()
            }
        } catch { localMessage = error.localizedDescription }
    }
    private func submit(_ item: PlannedExercise, manual: Bool?) {
        guard audioAvailable(item), !StudyPlanner.isListening(item.question) || heardAudio else { return }
        guard StudyPlanner.available(item, in: store.learningData) else {
            localMessage = "题目或原卷依据已更正，请返回安排重新选题。"
            return
        }
        var saved: Attempt?
        if !uncued && paper == nil {
            do {
                saved = try store.recordScreenAttempt(
                    item, response: response, hinted: hinted, guessed: guessed,
                    manualCorrect: manual, presentationID: presentation)
            } catch {
                store.notice = error.localizedDescription
                return
            }
        } else {
            let ok = store.update { data in
                if uncued {
                    saved = UncuedCheck.submit(item, viewID: presentation, response: response, guessed: guessed, in: &data)
                } else {
                    saved = StudyPlanner.record(
                        item, response: response, hinted: hinted, guessed: guessed, manualCorrect: manual,
                        onPaper: true, into: &data, confirmedPaperQuestion: confirmedPaperQuestion,
                        presentationID: presentation, sheetID: paper)
                }
            }
            guard ok else { return }
        }
        if let saved {
            feedback = saved
            grading = false
        } else {
            localMessage = "此题已在今天作答，或原卷校对状态已变更。请返回今日安排重新组题。"
        }
    }
    private func resolve(_ sheet: PracticeSheet) -> [PlannedExercise] {
        sheet.remaining(in:store.learningData)
    }
    private func printSet(_ items: [PlannedExercise]) {
        guard !items.isEmpty, items.allSatisfy({ StudyPlanner.available($0, in: store.learningData) }) else {
            localMessage = "题目状态已更正，请重新组卷。"
            return
        }
        guard items.allSatisfy(audioAvailable) else { return }
        let sheet = PracticeSheet(entries: items.map { PaperEntry(parentID: $0.root.id, questionID: $0.id, issuedSignature: PaperEntry.signature(of: $0.question, root: $0.root)) }, omitsListeningTranscript: true)
        guard let doc = PracticePrinting.document(items: items, sheet: sheet) else {
            localMessage = "无法生成练习打印稿。"
            return
        }
        guard let op = doc.printOperation(for: .shared, scalingMode: .pageScaleToFit, autoRotate: true) else {
            return
        }
        do { try store.printPaperSheet(sheet, items: items) { op.run() } }
        catch { localMessage = error.localizedDescription }
    }
}

enum PracticePrinting {
    static func document(items: [PlannedExercise], sheet: PracticeSheet) -> PDFDocument? {
        var text =
            "高三英语 · 巩固练习\n练习单 " + String(sheet.id.uuidString.prefix(6)) + "　"
            + sheet.created.formatted(date: .abbreviated, time: .omitted) + "\n"
        for (i, item) in items.enumerated() {
            let q = item.question
            text += "\n" + String(i + 1) + ". " + q.kind + " · " + q.origin + "\n"
            if StudyPlanner.isListening(q) { text += "请配合本题音频听后作答。在「纸上回录」找到本练习单，按纸单题号播放。\n" }
            if !q.passageBeforeSubmission.isEmpty { text += q.passageBeforeSubmission + "\n" }
            text += q.prompt + "\n"
            for (j, t) in q.options.enumerated() { text += optionLabel(j) + ". " + t + "\n" }
            text +=
                StudyPlanner.isWriting(q)
                ? "\n作答　____________________________________\n\n__________________________________________\n"
                : "作答　____________　　猜答 □　　看过提示 □\n"
        }
        let content = NSAttributedString(
            string: text, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.black])
        return StudyPrint.document(content)
    }
}
