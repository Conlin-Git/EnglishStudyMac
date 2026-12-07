import Foundation

/// Original teaching notes. The reference opens the published paper at its source.
enum IndexedSources {
    private static let paper2025 = "https://img.gaokaozhitongche.com/resource/pdf/paper/202506/20250612062903_wcIo7x.pdf"
    private static let paper2026 = "https://www.woaigaokao.com/yingyu/6699.html"
    private static func entry(_ tail: String,_ year: String,_ section: String,_ url: String,_ skills: [String],_ note: String) -> ExamSource {
        ExamSource(id:UUID(uuidString:"0B1CD323-1E66-4A67-A097-0000000000" + tail)!,
                   title:year + " 全国二卷 · " + section,year:year,url:url,notes:note,skills:skills)
    }
    static let items = [
        entry("01","2025","阅读 A · 第 22 题",paper2025 + "#page=3",["阅读理解","范围限定","程度","同义改写"],"整理版阅读 A 篇第 2 小题，含听力整卷对应第 22 题。把河流几乎环绕城中心的空间描述改写成选项。可换成校园调查，考查学生是否保留限定词。"),
        entry("02","2025","语法填空 · 第 57 题",paper2025 + "#page=21",["语法填空","词性转换","形容词"],"整理版笔试第 37 空，含听力整卷为第 57 题。根据后面被修饰的名词判断空格所需词性。变式可更换词根和名词，保留形容词作定语的句法位置。"),
        entry("03","2025","应用文 · 询问来稿进度",paper2025,["应用文写作","写作","交际语气","任务要点"],"联系约稿对象时需同时表达询问和提醒。原创练习可改为校刊邀稿，按交际目的、要点覆盖及措辞得体程度人工核对。"),
        entry("04","2026","听力 · 第 1 题",paper2026,["听力","意图","信息定位"],"从周末计划对话辨认去市区的目的。可在原创音频中同时提及邀请、购物和另一人的活动，让学生把动作与正确的人物对应。"),
        entry("05","2026","听力 · 第 2 题",paper2026,["听力","推断","同义改写"],"根据游泳课仍在重复体能训练这一细节，推断说话者对进度的看法。变式可换成乐器课，保留由具体抱怨推出态度的过程。"),
        entry("06","2026","阅读 A · 第 21 题",paper2026,["阅读理解","范围限定","信息定位","比较"],"需要比较几家餐馆提供的服务，重点是题干所问的独有服务。变式可改用场馆服务表，把共同项目与仅一家提供的项目放在不同段。"),
        entry("07","2026","阅读 A · 第 22 题",paper2026,["阅读理解","细节定位","信息定位"],"题干给出菜品信息，要求跨餐馆条目定位。原创练习可使用社团活动清单，同时提供相似项目，要求依据两个条件选择。")
    ]
}
