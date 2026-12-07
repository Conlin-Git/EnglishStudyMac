import AppKit
import CoreGraphics

@MainActor enum SampleBook {
    static let examID = UUID(uuidString:"567C6A90-0C8B-4A48-89AB-3735A73AC730")!
    static func prepare(_ store: StudyStore) throws {
        guard store.data.exams.isEmpty else { return }
        var exam = Exam()
        exam.id = examID
        exam.name = "演示卷 · 校园开放日"
        exam.isDemo = true
        exam.expectedNumbers = ["21"]
        let passage = "Of the pupils who visited the science tent on Saturday, nearly all tried the water filter. Visitors to the music tent were not surveyed."
        let prompt = "Which statement is supported by the report?"
        let choices = ["All pupils visited the science tent.", "Most Saturday science-tent visitors tried the filter.", "Every visitor tried the water filter.", "The music tent attracted more visitors."]
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let pages: [(String,String,[String])] = [
            ("试卷","paper",["OPEN DAY   /   PRACTICE PAPER", passage, "21. " + prompt] + choices.enumerated().map { String(UnicodeScalar(65 + $0.offset)!) + ". " + $0.element }),
            ("答题卡","response",["OPEN DAY   /   STUDENT ANSWER CARD","21. C"]),
            ("参考答案","key",["OPEN DAY   /   ANSWER KEY","21. B","Evidence: nearly all of the pupils who visited the science tent on Saturday."])
        ]
        var items: [PageAsset] = []
        for (role,name,lines) in pages {
            let url = scratch.appendingPathComponent(name + ".png")
            try draw(lines, to:url)
            let file = try store.importFile(url)
            var page = PageAsset(examID:exam.id)
            page.role = role; page.file = file; page.name = name + ".png"
            page.text = lines.joined(separator:"\n"); page.state = "已识别"
            items.append(page)
        }
        var q = StudyQuestion()
        q.examID = exam.id; q.number = "21"; q.passage = passage; q.prompt = prompt
        q.options = choices; q.studentAnswer = "C"; q.answer = "B"; q.skill = "范围限定"
        q.cause = "把部分受访者扩大为所有参观者"; q.causeConfirmed = !q.cause.isEmpty; q.confirmed = true
        q.explanation = "范围由 who visited the science tent on Saturday 限定，nearly all 可以概括为 most。"
        q.correctedAt = Date().addingTimeInterval(-86400 * 2); q.pageIDs = items.map(\.id)
        var next = store.data
        next.exams.append(exam); next.pages += items; next.questions.append(q)
        try store.commit(next)
    }

    static func draw(_ lines: [String], to url: URL) throws {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:1120, pixelsHigh:1440, bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0),
              let ctx = NSGraphicsContext(bitmapImageRep:bitmap) else { throw StudyError.message("无法生成演示图片。") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSColor.white.setFill(); NSBezierPath(rect:NSRect(x:0,y:0,width:1120,height:1440)).fill()
        var top: CGFloat = 1320
        for (i,line) in lines.enumerated() {
            let text = NSAttributedString(string:line,attributes:[.font:i == 0 ? NSFont.boldSystemFont(ofSize:40) : NSFont.systemFont(ofSize:32),.foregroundColor:NSColor.black])
            let height = ceil(text.boundingRect(with:NSSize(width:980,height:1000),options:[.usesLineFragmentOrigin,.usesFontLeading]).height)
            text.draw(with:NSRect(x:70,y:top-height,width:980,height:height+1),options:[.usesLineFragmentOrigin,.usesFontLeading])
            top -= (height + 28)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using:.png,properties:[:]) else { throw StudyError.message("无法编码演示图片。") }
        try png.write(to:url)
    }
}

extension SampleBook {
    static func prepareProfile(_ store: StudyStore) throws {
        try prepare(store)
        guard store.data.exams.count == 1, store.data.exams[0].id == examID else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        func question(_ number:String,_ skill:String,_ passage:String,_ prompt:String,_ options:[String],_ response:String,_ key:String,_ reason:String,_ cause:String="") -> StudyQuestion {
            var q = StudyQuestion()
            q.number=number; q.kind=options.isEmpty ? "语法填空" : "阅读理解"; q.skill=skill
            q.passage=passage; q.prompt=prompt; q.options=options; q.studentAnswer=response
            q.answer=key; q.explanation=reason; q.cause=cause; q.causeConfirmed = !cause.isEmpty; q.confirmed=true
            return q
        }
        let rounds: [(String,Int,[StudyQuestion])] = [
            ("演示卷 · 十月练习",25,[
                question("21","范围限定","Only members who joined the walking club in September received a free map.","Who received a free map?",["Every member.","Members who joined in September.","Only club leaders.","All September visitors."],"A","B","who joined ... 限定了领地图的成员范围。","忽略了限定条件"),
                question("22","时态","At noon yesterday, the school bell rang while the volunteers were still preparing lunch.","The bell ____ (ring) at noon yesterday.",[],"rang","rang","yesterday 指向已结束的过去事件。")
            ]),
            ("演示卷 · 十一月检测",10,[
                question("31","范围限定","Most of the families who returned the survey had used the new bus route. A second survey is planned for next month.","Which group had mostly used the new route?",["Everyone in town.","Every family with children.","The families who returned the survey.","All future passengers."],"A","C","问卷结果限于提交反馈的家庭。","忽略了限定条件"),
                question("32","范围限定","One of the two gardens opens on Sundays. The other garden opens only from Monday to Friday.","How many of the gardens open on Sundays?",["Both.","One.","Neither.","The text does not say."],"B","B","One of the two 表示两者中的一个。"),
                question("56","时态","The ranger moved to this village in 2019 and still lives here today.","The ranger ____ (live) here since 2019.",[],"lives","has lived|has been living","since 2019 和 still 表明动作从过去持续至今。","未结合时间状语判断时态")
            ])
        ]
        var next=store.data
        for (title,days,items) in rounds {
            var exam=Exam(name:title,isDemo:true)
            exam.expectedNumbers = items.map(\.number)
            exam.date=Calendar.current.date(byAdding:.day,value:-days,to:Date()) ?? Date()
            next.exams.append(exam)
            func page(_ role:String,_ filename:String,_ lines:[String],_ order:Int=0) throws -> PageAsset {
                let url=folder.appendingPathComponent(filename)
                try draw(lines,to:url)
                var asset=PageAsset(examID:exam.id)
                asset.name=filename; asset.role=role; asset.file=try store.importFile(url)
                asset.text=lines.joined(separator:"\n"); asset.state="已识别"; asset.order=order
                next.pages.append(asset)
                return asset
            }
            let card=try page("答题卡","answers-\(days).png",["STUDENT ANSWER CARD"] + items.map{$0.number+". "+$0.studentAnswer})
            let keys=try page("参考答案","keys-\(days).png",["ANSWER KEY"] + items.map{$0.number+". "+$0.answer})
            for (index,var q) in items.enumerated() {
                let opts=q.options.enumerated().map{String(UnicodeScalar(65+$0.offset)!)+". "+$0.element}
                let paper=try page("试卷","paper-\(days)-\(q.number).png",["ENGLISH PRACTICE",q.passage,q.number+". "+q.prompt]+opts,index)
                q.pageIDs=[paper.id,card.id,keys.id]; q.examID=exam.id; q.correctedAt=exam.date
                next.questions.append(q)
            }
        }
        try store.commit(next)
    }
}
