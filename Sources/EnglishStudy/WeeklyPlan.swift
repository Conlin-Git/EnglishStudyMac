import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct WeekFocus: Identifiable {
    let evidence: SkillEvidence
    let question: StudyQuestion
    let examName: String
    let available: Bool
    let freshAvailable: Bool
    var id: UUID { question.id }
}

struct StudyWeek {
    struct Day: Identifiable {
        let id: Int
        let date: Date
        let title: String
        let action: String
        let minutes: Int
    }
    var focuses: [WeekFocus]
    var days: [Day]
    var pending: Int
    var otherSkills: Int
    var offersTextCheck = false
    let demo: Bool

    init(data: StudyData, pending: Int = 0, now: Date = Date(), calendar: Calendar = .current, history: StudyData? = nil) {
        demo = !data.exams.isEmpty && data.exams.allSatisfy(\.isDemo)
        let candidates = WeaknessAnalysis.profile(data).filter { $0.detailed && !$0.wrong.isEmpty }
        let exams = Dictionary(uniqueKeysWithValues:data.exams.map { ($0.id,$0.name) })
        let (seen, firstTransfers) = StudyPlanner.exposureHistory(data, through:now)
        var active: [WeekFocus] = []
        var activeCount = 0
        for skill in candidates {
            guard let q = skill.wrong.first(where: { !StudyPlanner.status(for:$0,in:data,first:firstTransfers,now:now).mastered }) else { continue }
            activeCount += 1
            if active.count < 2 {
                let pool = StudyPlanner.variants(for:q,in:data)
                active.append(WeekFocus(evidence:skill, question:q, examName:q.examID.flatMap{exams[$0]} ?? "原卷",
                    available:StudyPlanner.canUse(q,data:data) || !pool.isEmpty,
                    freshAvailable:pool.contains { !seen.contains(StudyMaterial($0)) }))
            }
        }
        focuses = active
        otherSkills = activeCount - active.count
        self.pending = pending
        days = []
        guard let first = active.first else { return }
        let today = calendar.startOfDay(for:now)
        // Anchor seven-day cycles to the first confirmed exam mistake instead of restarting every time the view opens.
        let initial = calendar.startOfDay(for:data.questions.filter(\.isMistake).map(\.correctedAt).min() ?? now)
        let elapsed = max(0,calendar.dateComponents([.day],from:initial,to:today).day ?? 0)
        let start = calendar.date(byAdding:.day,value:-(elapsed % 7),to:today) ?? today
        let second = active.count > 1 ? active[1] : first
        var mixedActions: [String] = []
        let textFocus = active.filter { !StudyPlanner.isListening($0.question) && !StudyPlanner.isWriting($0.question) }
        if !textFocus.isEmpty {
            let skills = Set(textFocus.map { $0.evidence.id })
            offersTextCheck = UncuedCheck.plan(in: data, history: history ?? data, now: now)
                .contains { skills.contains(WeaknessAnalysis.skill(of: $0.root) ?? "") }
            mixedActions.append(offersTextCheck
                ? "可在「今日练习」做陌生材料小测，交卷后指出决定答案的线索。"
                : "请老师从学校作业中挑一道未讲过的同类题，独立作答后再核对依据。")
        }
        if active.contains(where: { StudyPlanner.isListening($0.question) }) {
            mixedActions.append("选一段没听过的原音，听完作答；回放时找出改变判断的那句话。")
        }
        if active.contains(where: { StudyPlanner.isWriting($0.question) }) {
            mixedActions.append("按同一评分要求换一道写作任务，独立写出关键句，请老师对照批注复评。")
        }
        let schedule: [(String,String,Int)] = [
            ("订正 · " + first.evidence.id,first.evidence.lesson.steps.joined(separator:"　"),first.evidence.lesson.minutes),
            ("换材料独立作答 · " + first.evidence.id,first.evidence.lesson.transferCheck,10),
            (active.count > 1 ? "订正 · " + second.evidence.id : "讲清错因 · " + first.evidence.id,
             active.count > 1 ? second.evidence.lesson.steps.joined(separator:"　") : "遮住解析，重新做原题，再用一句话说清原答错在哪里。可参考另一道题的写法：" + first.evidence.lesson.example,
             active.count > 1 ? second.evidence.lesson.minutes : 8),
            ("迁移练习 · " + second.evidence.id,second.evidence.lesson.transferCheck,10),
            ("检查薄弱环节 · " + first.evidence.id,"回看本周错答、猜答或需要提示的一道题。" + first.evidence.lesson.retry,10),
            ("换材料复练",mixedActions.joined(separator:"　"),12),
            ("回顾本周，安排延迟复测","查看学习周报，分别记录原题重做和陌生材料首次独立答对的题数。给下个到期日保留一份未见材料，再错就回看证据并重新排期。",8)
        ]
        days = schedule.enumerated().map { i,s in
            let focus = [2,3].contains(i) ? second : first
            let needsTransfer = [0,1,2,3].contains(i)
            if needsTransfer && !focus.freshAvailable && (i != 2 || active.count > 1 || !focus.available) {
                let audio = StudyPlanner.isListening(focus.question)
                let action = audio
                    ? "先补齐可播放的原音与核对过的题面，再准备同考点的新听力材料。"
                    : "先回看已核原卷，补充并审核一份未见的同考点材料后再测。"
                return Day(id:i,date:calendar.date(byAdding:.day,value:i,to:start) ?? start,
                           title:"补充材料 · " + focus.evidence.id,action:action,minutes:5)
            }
            return Day(id:i,date:calendar.date(byAdding:.day,value:i,to:start) ?? start,title:s.0,action:s.1,minutes:s.2)
        }
    }

    func printable() -> PDFDocument? {
        guard let firstDay = days.first, let lastDay = days.last else { return nil }
        let output = NSMutableAttributedString()
        func append(_ text:String,size:CGFloat=11.5,bold:Bool=false) {
            let style=NSMutableParagraphStyle(); style.paragraphSpacing=5; style.lineSpacing=2
            let font = bold ? NSFont.boldSystemFont(ofSize:size) : NSFont.systemFont(ofSize:size)
            output.append(NSAttributedString(string:text+"\n",attributes:[.font:font,.foregroundColor:NSColor.black,.paragraphStyle:style]))
        }
        append("2027 届英语 · 七天学习单",size:20,bold:true)
        append((demo ? "演示题库　" : "") + firstDay.date.formatted(date:.abbreviated,time:.omitted) + " 至 " + lastDay.date.formatted(date:.abbreviated,time:.omitted))
        for focus in focuses {
            let r=focus.evidence
            append(r.id + " · " + r.level,size:14,bold:true)
            append("已核对作答中错 \(r.wrong.count) / \(r.items.count) 道。原卷示例：\(focus.examName)第 \(focus.question.number) 题。")
            append("示例：" + r.lesson.example)
        }
        append("本周期安排",size:15,bold:true)
        for day in days {
            append(day.date.formatted(.dateTime.month().day()) + "　" + day.title + "　约 \(day.minutes) 分钟",bold:true)
            append(day.action)
        }
        if pending > 0 { append("还有 \(pending) 项试卷核对待办，请从“试卷与答题卡”补齐。") }
        return StudyPrint.document(output)
    }
}

struct WeeklyPlanView: View {
    @EnvironmentObject private var store: StudyStore
    let openPractice: (UUID)->Void
    let openCoverage: ()->Void
    let openAuthor: (UUID)->Void
    var openDaily: (() -> Void)? = nil

    var body: some View {
        let week = StudyWeek(data:store.learningData,pending:store.coverageCounts.attention,history:store.data)
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                HStack {
                    Text("七天学习单").font(StudyUI.title)
                    Spacer()
                    if !week.days.isEmpty {
                        Button("保存 PDF…",systemImage:"square.and.arrow.down"){ save(week) }
                    }
                }
                if week.focuses.isEmpty {
                    Text("当前没有需要安排专项练习的已确认考点。可先核对原卷、补充具体考点，或复查已掌握的题。").foregroundStyle(StudyUI.secondary)
                    Button("核对试卷和考点",action:openCoverage).studyPrimary()
                } else {
                    Text("本周期集中练 \(week.focuses.count) 个考点，用时见每日安排。\(week.otherSkills > 0 ? "其余 \(week.otherSkills) 个考点可在“个人薄弱点”查看。" : "")").foregroundStyle(StudyUI.secondary)
                    ForEach(week.focuses) { item in
                        HStack(alignment:.center) {
                            VStack(alignment:.leading,spacing:8) {
                                Text(item.evidence.id + " · " + item.evidence.level).font(StudyUI.body.weight(.semibold))
                                Text(item.examName + " · 第 " + item.question.number + " 题").font(StudyUI.body).foregroundStyle(StudyUI.secondary)
                            }
                            Spacer()
                            Button("做专项练习"){openPractice(item.id)}.disabled(!item.available)
                            Button("补充新题"){openAuthor(item.id)}
                        }.padding(12).background(StudyUI.surface,in:RoundedRectangle(cornerRadius:8))
                    }
                    ForEach(week.days) { day in
                        HStack(alignment:.top,spacing:16) {
                            VStack(alignment:.leading,spacing:4) {
                                Text(day.date.formatted(.dateTime.month().day())).bold()
                                if Calendar.current.isDateInToday(day.date) {Text("今天").font(StudyUI.caption).foregroundStyle(StudyUI.text)}
                            }.frame(width:75,alignment:.leading)
                            VStack(alignment:.leading,spacing:8) {
                                Text(day.title + "　·　约 \(day.minutes) 分钟").font(StudyUI.body.weight(.semibold))
                                Text(day.action).foregroundStyle(StudyUI.secondary).fixedSize(horizontal:false,vertical:true)
                                if day.id == 5, week.offersTextCheck, let openDaily {
                                    Button("去今日练习选小测", action: openDaily)
                                }
                            }
                        }
                        Divider()
                    }
                }
            }.padding(24).frame(maxWidth:1000,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func save(_ week:StudyWeek) {
        guard let doc=week.printable() else {store.notice="学习单生成失败。";return}
        let panel=NSSavePanel(); panel.allowedContentTypes=[.pdf]
        panel.nameFieldStringValue=(week.demo ? "演示-" : "") + "高三英语七天学习单.pdf"
        guard panel.runModal() == .OK, let url=panel.url else {return}
        do {
            guard let pdf=doc.dataRepresentation() else {throw StudyError.message("无法生成 PDF 数据。")}
            try pdf.write(to:url,options:.atomic)
        } catch {store.notice=error.localizedDescription}
    }
}
