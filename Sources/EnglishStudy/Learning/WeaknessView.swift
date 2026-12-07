import SwiftUI

struct SkillEvidence: Identifiable {
    var id: String
    var detailed: Bool
    var items: [StudyQuestion]
    var recent: [StudyQuestion]
    var prior: [StudyQuestion]
    var transfer: [Attempt]
    var repeatedRows: Int
    var distinctItems: Int
    var independentWrongMaterials: Int
    var independentWrongExamCount: Int
    var activeInLatestPapers: Bool

    var crossExam: Bool { independentWrongExamCount >= 2 }
    var level: String {
        if !detailed { return "待细分考点" }
        if wrong.isEmpty { return "当前无已核失分" }
        if crossExam && items.count >= 4 && wrong.count < items.count { return "多份卷有独立失分证据" }
        if crossExam { return "已见跨卷错例，覆盖有限" }
        if wrong.count > 1 && independentWrongMaterials < 2 { return "集中在同一材料或目标词" }
        return "观察中，需补充作答"
    }
    var margin: String {
        var text =
            "已录入的 " + String(items.count) + " 次原卷作答涉及 " + String(distinctItems) + " 道不同题，失分来自 "
            + String(independentWrongMaterials) + " 组不同材料或目标词；其中 " + String(independentWrongExamCount)
            + " 份卷各提供此前未见的失分材料。"
        if repeatedRows > 0 { text += " 已合并同卷重复记录 " + String(repeatedRows) + " 条。" }
        if !wrong.isEmpty && wrong.count == items.count {
            text += " 当前分母全为错答，需补同考点正确作答，暂不估计总体失分率。"
        } else if items.count < 4 || examCount < 2 {
            text += " 当前样本少，可作为复盘线索。"
        }
        return text
    }
    var priority: Int {
        if wrong.isEmpty { return 0 }
        let active = activeInLatestPapers
        if detailed && active && crossExam { return 4 }
        if detailed && active { return 3 }
        if active { return 2 }
        return 1
    }
    var priorityRatio: Double {
        let recentRate = Double(recent.filter(\.isMistake).count + 1) / Double(recent.count + 3)
        let overallRate = Double(wrong.count + 1) / Double(items.count + 3)
        return (2 * recentRate + overallRate) / 3
    }

    var wrong: [StudyQuestion] { items.filter(\.isMistake) }
    var wrongExamCount: Int { Set(wrong.compactMap(\.examID)).count }
    var examCount: Int { Set(items.compactMap(\.examID)).count }
    var causes: [(String, Int)] {
        Dictionary(
            grouping: wrong.compactMap { q -> String? in
                let c = q.cause.trimmingCharacters(in: .whitespacesAndNewlines)
                return c.isEmpty || q.causeConfirmed != true ? nil : c
            }, by: { $0 }
        ).map { ($0.key, $0.value.count) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
    var independent: Int { transfer.filter { $0.correct && !$0.guessed }.count }
    var trend: String {
        guard wrong.count < items.count, Set(recent.compactMap(\.examID)).count >= 2, recent.count >= 3,
            prior.count >= 3, Set(recent.map(StudyMaterial.itemKey)).count >= 3,
            Set(prior.map(StudyMaterial.itemKey)).count >= 3
        else { return "趋势样本不足" }
        let lhs = recent.filter(\.isMistake).count * prior.count
        let rhs = prior.filter(\.isMistake).count * recent.count
        return lhs == rhs ? "两段失分比例持平" : (lhs < rhs ? "近期已录入题的失分比例较低" : "近期已录入题的失分比例较高")
    }

}

enum WeaknessAnalysis {
    static func uncertain(_ text: String) -> Bool {
        ["猜", "疑似", "可能", "待核", "待确认", "不确定", "待查", "推测"].contains { text.contains($0) }
    }

    private static let broad: Set<String> = [
        "英语", "阅读", "语法", "词汇", "写作", "听力", "阅读理解", "七选五", "语法填空", "完形填空", "应用文写作", "读后续写", "其他", "待标注", "未知",
    ]
    private static let aliases = [
        "阅读推断": "推理判断", "阅读推理判断": "推理判断", "推理判断题": "推理判断",
        "范围与程度限定": "范围限定", "范围与程度限制": "范围限定", "范围限定词": "范围限定",
        "非谓语": "非谓语动词", "谓语时态": "时态", "动词时态": "时态", "主语和谓语一致": "主谓一致",
    ]
    static func skill(of q: StudyQuestion) -> String? {
        let text = q.skill.precomposedStringWithCompatibilityMapping
            .lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        var pieces = text.components(separatedBy: "/").map { part in
            let clean = part.trimmingCharacters(in: .whitespaces)
            return clean.allSatisfy { $0.isWhitespace || !$0.isASCII }
                ? clean.replacingOccurrences(of: " ", with: "") : clean
        }
        while pieces.count > 1 && (broad.contains(pieces[0]) || pieces[0] == q.kind) { pieces.removeFirst() }
        let key = pieces.joined(separator: " / ")
        if ["词义猜测", "猜测词义", "推断词义", "词义推测", "猜词"].contains(key) { return "词义推断" }
        guard !key.isEmpty, key != q.kind, !broad.contains(key), !uncertain(key) else { return nil }
        return aliases[key] ?? key
    }

    static func pendingReview(_ data: StudyData) -> [StudyQuestion] {
        data.questions.filter { q in
            guard q.parentID == nil && (q.origin == "试卷" || q.examID != nil),
                !q.studentAnswer.isEmpty || q.manualWrong != nil
            else { return false }
            return !q.confirmed || q.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || (StudyPlanner.isWriting(q) && q.manualWrong == nil)
        }.sorted { $0.correctedAt > $1.correctedAt }
    }

    static func profile(_ data: StudyData, firstTransfers: Set<UUID>? = nil) -> [SkillEvidence] {
        let dates = Dictionary(uniqueKeysWithValues: data.exams.map { ($0.id, $0.date) })
        let questions = data.questions.filter { q in
            q.parentID == nil && (q.origin == "试卷" || q.origin == "真题") && q.confirmed
                && !q.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (!q.studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || q.manualWrong != nil)
                && (!StudyPlanner.isWriting(q) || q.manualWrong != nil)
        }
        // A second paper supports recurrence only if at least one of its missed materials had not
        // appeared on any earlier paper, including materials answered correctly at the time.
        let byExam = Dictionary(grouping: questions.compactMap { q in q.examID.map { ($0, q) } }, by: { $0.0 })
        let exams = data.exams.filter { byExam[$0.id] != nil }.sorted { left, right in
            if left.date != right.date { return left.date < right.date }
            let lc = byExam[left.id]?.count ?? 0
            let rc = byExam[right.id]?.count ?? 0
            return lc == rc ? left.id.uuidString < right.id.uuidString : lc > rc
        }
        var earlierMaterial = MaterialHistory()
        var newMistakes = Set<UUID>()
        for exam in exams {
            let rows = byExam[exam.id] ?? []
            for (_, q) in rows where q.isMistake && !earlierMaterial.contains(StudyMaterial(q)) {
                newMistakes.insert(q.id)
            }
            for (_, q) in rows { earlierMaterial.add(StudyMaterial(q)) }
        }
        let latestIDs = Set(exams.suffix(2).map(\.id))
        let first = firstTransfers ?? StudyPlanner.firstTransfers(data)
        let groups = Dictionary(grouping: questions, by: { skill(of: $0) ?? ("待细分 · " + $0.kind) })
        return groups.map { name, raw in
            let pool = Dictionary(
                grouping: raw, by: { q in (q.examID ?? q.id).uuidString + "/" + StudyMaterial.itemKey(q) }
            ).values.compactMap { records in records.max { a, b in a.correctedAt < b.correctedAt } }
            let sorted = pool.sorted {
                let a = $0.examID.flatMap { dates[$0] } ?? $0.correctedAt
                let b = $1.examID.flatMap { dates[$0] } ?? $1.correctedAt
                return a != b ? a > b : $0.number.localizedStandardCompare($1.number) == .orderedAscending
            }
            let knownExams = Set(pool.compactMap(\.examID)).filter { dates[$0] != nil }.sorted {
                dates[$0] != dates[$1] ? dates[$0]! > dates[$1]! : $0.uuidString < $1.uuidString
            }
            let recentExams = Set(knownExams.prefix(2))
            let earlierExams = Set(knownExams.dropFirst(2))
            let ids = Set(raw.map(\.id))
            var history = MaterialHistory()
            var materialCount = 0
            for q in sorted.filter(\.isMistake) {
                let m = StudyMaterial(q)
                if !history.contains(m) { materialCount += 1 }
                history.add(m)
            }
            return SkillEvidence(
                id: name, detailed: sorted.first.flatMap(skill) != nil, items: sorted,
                recent: sorted.filter { q in q.examID.map { recentExams.contains($0) } ?? false },
                prior: sorted.filter { q in q.examID.map { earlierExams.contains($0) } ?? false },
                transfer: data.attempts.filter { ids.contains($0.parentID) && first.contains($0.id) && !$0.hinted && QuestionQuality.countsAsLearningEvidence($0,data:data) },
                repeatedRows: raw.count - pool.count, distinctItems: Set(pool.map(StudyMaterial.itemKey)).count,
                independentWrongMaterials: materialCount,
                independentWrongExamCount: Set(raw.filter { newMistakes.contains($0.id) }.compactMap(\.examID)).count,
                activeInLatestPapers: pool.contains { q in
                    q.isMistake && (q.examID.map { latestIDs.contains($0) } ?? true)
                })
        }.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            if a.priorityRatio != b.priorityRatio { return a.priorityRatio > b.priorityRatio }
            if a.independentWrongMaterials != b.independentWrongMaterials {
                return a.independentWrongMaterials > b.independentWrongMaterials
            }
            return a.id < b.id
        }
    }
}

struct WeaknessView: View {
    @EnvironmentObject private var store: StudyStore
    var onPractice: (UUID) -> Void
    var onAuthor: (UUID) -> Void
    @State private var selected: String?
    @State private var preview: PageAsset?
    @State private var editing: StudyQuestion?
    private func ratio(_ items: [StudyQuestion]) -> String {
        String(items.filter(\.isMistake).count) + "/" + String(items.count)
    }
    var body: some View {
        let rows = WeaknessAnalysis.profile(store.learningData)
        let pending = WeaknessAnalysis.pendingReview(store.data)
        VStack(alignment: .leading, spacing: 8) {
            Text("个人薄弱点").font(StudyUI.title)
            Text("按本人的已核对作答统计，答对和答错都计入分母。仅录错题的试卷会高估失分比例。").foregroundStyle(StudyUI.secondary)
            if !pending.isEmpty {
                DisclosureGroup("待补证据（" + String(pending.count) + " 道）") {
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(pending) { q in
                                Button("核对 " + q.kind + " 第 " + q.number + " 题 · " + String(q.prompt.prefix(40))) {
                                    editing = q
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 100)
                }
            }
            if rows.isEmpty {
                ContentUnavailableView(
                    "尚无可分析的原卷作答", systemImage: "magnifyingglass",
                    description: Text("在试卷校对中确认学生原答、参考答案和具体考点，并录入同考点的正确作答。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LearningBrowser(title: "选择考点", items: rows, selection: $selected, name: { $0.id }) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.id).font(StudyUI.body.weight(.semibold)).lineLimit(2)
                        Text("失分 " + ratio(r.items) + " · " + String(r.wrongExamCount) + " 份错卷").font(StudyUI.caption)
                            .foregroundStyle(StudyUI.secondary)
                    }
                } detail: { r in
                    detail(r)
                }
            }
        }.padding(24)
            .sheet(item: $editing) { q in LearningEditView(question: q).environmentObject(store) }
            .sheet(item: $preview) { page in LearningPageView(url: store.fileURL(page.file), page: page) }
    }
    private func detail(_ r: SkillEvidence) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(r.id).font(StudyUI.section)
                Text(
                    "原卷失分 " + ratio(r.items) + " 道，覆盖 " + String(r.examCount) + " 份试卷，其中 " + String(r.wrongExamCount)
                        + " 份出现失分。")
                Text(r.level).font(StudyUI.body.weight(.semibold)).foregroundStyle(StudyUI.text)
                Text(r.margin).font(StudyUI.body).foregroundStyle(StudyUI.secondary)
                Divider()
                Text("前后两段表现").font(StudyUI.body.weight(.semibold))
                Text("该考点最近两份卷失分 " + ratio(r.recent) + " 道，此前试卷失分 " + ratio(r.prior) + " 道。")
                Text(r.trend).font(StudyUI.body).foregroundStyle(StudyUI.secondary)
                Text(
                    r.transfer.isEmpty
                        ? "暂无新材料的首次无提示作答记录。"
                        : "新材料首次无提示独立答对 " + String(r.independent) + "/" + String(r.transfer.count) + " 道。猜答计入作答数。")
                Divider()
                Text("记录的具体错因").font(StudyUI.body.weight(.semibold))
                if r.causes.isEmpty { Text("尚无已确认的具体错因。").foregroundStyle(StudyUI.secondary) }
                ForEach(r.causes, id: \.0) { cause, count in Text(cause + " · " + String(count) + " 次") }
                let unclassified = r.wrong.count - r.causes.reduce(0) { $0 + $1.1 }
                if unclassified > 0 {
                    Text(String(unclassified) + " 条错题的错因需要学生复盘确认。").font(StudyUI.caption).foregroundStyle(
                        StudyUI.secondary)
                }
                let lesson = r.lesson
                Text("学习方案 · " + String(lesson.minutes) + " 分钟").font(StudyUI.body.weight(.semibold))
                ForEach(lesson.steps, id: \.self) { Text($0) }
                Text("例子　" + lesson.example)
                Text("迁移检验　" + lesson.transferCheck)
                Text("未达标时　" + lesson.retry)
                if let first = r.wrong.first {
                    LearningActions {
                        Button(r.detailed ? "练这个考点" : "重做这道原题") { onPractice(first.id) }.studyPrimary()
                        Button("补材料 / 出专项题") { onAuthor(first.id) }
                        Button("复核考点和错因") { editing = first }
                    }
                }
                DisclosureGroup("原卷证据（" + String(r.items.count) + " 条）") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(r.items) { q in
                            let exam = store.data.exams.first { $0.id == q.examID }
                            VStack(alignment: .leading, spacing: 8) {
                                Text(
                                    (exam?.name ?? q.origin) + " · 第 " + q.number + " 题 · "
                                        + (q.isMistake ? "失分" : "答对")
                                ).font(StudyUI.body.weight(.semibold))
                                Text(q.prompt).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).studyHand()
                                if !q.skill.isEmpty {
                                    Text("原卷标签　" + q.skill).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                                }
                                if !q.cause.isEmpty {
                                    Text((q.causeConfirmed == true ? "已核对错因　" : "待核解释　") + q.cause).font(
                                        StudyUI.caption)
                                }
                                if q.isMistake { Button("订正这道题") { editing = q } }
                                let pages = store.data.pages.filter { q.pageIDs.contains($0.id) }
                                ForEach(pages) { page in
                                    Button {
                                        preview = page
                                    } label: {
                                        Label(
                                            page.role + " · " + page.name + " · 第 " + String(page.index + 1) + " 页",
                                            systemImage: "doc.viewfinder")
                                    }
                                }
                                Text("原答 " + (q.studentAnswer.isEmpty ? "空白" : q.studentAnswer) + "　参考 " + q.answer)
                                    .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
        }.frame(maxWidth: .infinity)
    }
}
