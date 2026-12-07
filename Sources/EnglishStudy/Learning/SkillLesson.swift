import Foundation

struct SkillLesson {
    var minutes: Int
    var steps: [String]
    var example: String
    var transferCheck: String
    var retry: String
}

extension SkillEvidence {
    var lesson: SkillLesson {
        let kind = wrong.first?.kind ?? items.first?.kind ?? ""
        let modalitySpecific = ["听力","续写","应用文","作文","写作"].contains(where:kind.contains)
        let target = modalitySpecific ? kind : (detailed ? id : "") + " " + kind
        let templates: [(tags: [String], action: String, check: String, example: String)] = [
            (
                ["范围", "限定", "程度", "绝对化"], "在原文和选项分别圈出人群、时间和数量词，把两者各缩写成一句。", "写明哪个限定词必须保留，再排除范围扩大的一项。",
                "Most of those who replied 支持“大部分回复者”，无法推出“大部分学生”。"
            ),
            (
                ["词义推断"], "圈出目标词，向前后各读一句，找解释、例子、对照或结果；先用自己的话说一个临时释义。", "在含有另一个目标词的新材料里，独立写一个临时释义，再把它代回原句检验。", "The path was soggy. With each step water rose around our shoes. 后一句帮助判断 soggy 描述路面湿透了。"
            ),
            (
                ["推断", "推理", "态度"], "在相关段找两条证据，写一句只跨一步的结论，再找出干扰项增加的假设。", "标出证据句，并说出另一个选项需要额外假设什么。",
                "She packed a spare map after her phone failed 可推知她这次提前准备。"
            ),
            (
                ["同义", "细节", "定位", "改写"], "用题干中的人名、时间或动作定位原句，给主语、动作和对象分别画线。", "用自己的英文把证据句改写一遍，核对事件和指代对象。",
                "The workshop was put off 与 The workshop was postponed 描述同一件事。"
            ),
            (
                ["主旨", "标题", "段落大意"], "每段写一个动词短语，合并成覆盖全篇的一句话，再排除只概括一段的标题。", "用两个不同段落的内容支持所选标题。",
                "若三段分别写提议、试行和修订，标题只写试行第一天，覆盖面就不足。"
            ),
            (
                ["转折", "衔接", "七选五", "指代", "篇章逻辑"], "标出空前空后的评价方向、代词和重复词；将候选句放回去，前后各读一句。", "写出一个连接信号和一个前后指代对象后再选。",
                "The path was shorter. However, it was steeper. 第二句修正前句带来的优势。"
            ),
            (
                ["主谓一致"], "在完整句中圈主语中心词，括起介词短语或插入语，再确定谓语数。", "用新句画主语到谓语的连线，再填词。",
                "The box of letters is heavy. 主语中心词是 box。"
            ),
            (
                ["非谓语", "分词", "不定式", "动名词"], "先圈有限谓语，再判断空格与逻辑主语的主被动关系、动作目的或固定搭配。", "换一个动词和一个语境，并说明为什么用该形式。",
                "The sign, painted yesterday, is already dry. 主句谓语是 is，牌子被涂漆。"
            ),
            (
                ["时态", "完成时", "语态"], "画时间轴，标出参照点和目标动作，再确定动作是否持续、是否被动。", "先写两件事的先后或持续关系，再填动词。",
                "By the time I arrived, the gate had closed. 关门早于抵达。"
            ),
            (
                ["词形", "派生", "词性"], "判断空格在句中作何成分，再写目标词族的名词、动词、形容词形式。", "用不同词根的同结构新句判断词性，再检查拼写。",
                "a useful tool 中 useful 修饰名词；its usefulness 中需名词。"
            ),
            (
                ["从句", "关系词"], "划出主句与从句边界，检查从句缺主语、宾语还是状语，再选择连接词。", "换先行词和从句语境，写出空格在从句中的作用。",
                "the town where we met 中，we met 的主谓结构完整；where 表示相遇的地点，作地点状语。"
            ),
            (
                ["语境", "词义", "完形", "搭配", "词汇", "拼写"], "在空格前后各找一条情境线索，先用中文预测词义，再带入候选词和搭配。", "换目标词与叙事情境，写出排除最近义干扰项的一条理由。",
                "They retraced their steps to the last sign. 返回上一处标志需要 retraced。"
            ),
            (
                ["听力", "听辨", "数字", "说话人"], "第一次连续听，记说话人和问题；重听关键片段，圈出改口、否定、时间或数字变化。", "使用另一段有配套音频的材料，首次播放后独立回答，再查原文。",
                "We planned to leave at nine, but make that ten. 应记录更改后的十点。"
            ),
            (
                ["续写", "人物", "情节"], "从原文摘出人物动机和两处伏笔，先写每段末句，再补动作与回应。", "换新材料写一段，由老师核对人物动机、衔接及语言三项。",
                "故事前文提到一封未寄的信，结尾安排寄信可回应伏笔。"
            ),
            (
                ["应用文", "写作", "作文"], "圈出交际对象、目的和要点；逐项写对应句，再检查语气和动词形式。", "换收信人及目的，由老师对照任务清单标出遗漏或不合语境的句子。",
                "邀请同学参加活动时应交代活动、时间地点，并说明如何回复。"
            ),
        ]
        let matched = templates.first { t in t.tags.contains(where: target.contains) }
        var action = matched?.action ?? "从原题写出所考能力、解题依据和自己卡住的那一步，请核对人确认，再在新材料上执行这一动作。"
        if !detailed { action = "先和学生口述当时的解题步骤，把“" + kind + "”细分成能操作的一项能力。" + action }
        let rule = matched?.check ?? "换一个情境，独立作答后用一句话说明判断依据。"
        let example =
            matched?.example ?? wrong.first.map { "取自当前原题：" + String($0.prompt.prefix(115)) + "；指出解这道题需要的具体动作。" }
            ?? "用本周新卷补充一个带答案依据的例子。"
        let cause: String
        if let verified = causes.first {
            cause = "对照已确认的“" + verified.0 + "”，指出原答在哪一步偏离证据。"
        } else {
            cause = "让学生复述作答理由，记录一个待验证的解释，并在核对后标记原因。"
        }
        if let item = wrong.first ?? items.first, StudyPlanner.isWriting(item) {
            let continuation = item.kind.contains("续写")
            let rewrite = continuation
                ? "从原文和给定段首各圈一条约束，改写一个关键动作，再读一遍它怎样接到下一段。"
                : "从题目要求和老师批注中选一个遗漏点，写一句适合收信人的表达，再核对它是否把事情交代清楚。"
            return SkillLesson(
                minutes: 15,
                steps: [
                    "3 分钟 · 读任务要求、原稿和批注。" + cause,
                    "8 分钟 · " + rewrite,
                    "4 分钟 · 把原句与改写并排，请老师按本题的这项要求复评；老师暂时不在，可先留稿。",
                ],
                example: example,
                transferCheck: continuation
                    ? "另选一段未讲过的故事，独立写出承上启下的一段，请老师结合段首和人物行为评读。若写完整篇，按校内要求另留时间。"
                    : "换一个读者或交际目的，独立写一个回应任务要点的小段，请老师沿用这次卷面的相应评分要求复评。",
                retry: "带上原稿、改写和同一条评分要求，请老师指出仍需修改的一处。完成一处改写后，可另约时间在新题上复核。")
        }
        if let item = wrong.first ?? items.first, StudyPlanner.isListening(item) {
            return SkillLesson(
                minutes: 12,
                steps: [
                    "3 分钟 · 按本次试卷的播放要求听原音，记录你的原选项和当时听到的信息。",
                    "5 分钟 · 重听决定答案的片段，对照文字核实说话人、态度或改口处。" + cause,
                    "4 分钟 · 收起文字再听，复述决定答案的一句话。缺原音时先向老师补齐。",
                ],
                example: example,
                transferCheck: "换未听过的音频，先按约定的播放次数听完并独立作答，再查原文。记录关键词与说话人；若看了文字或额外重听，请标记提示。",
                retry: "重听出错的短句，分辨是未听出词音、混淆说话人还是漏掉改口。补一段有原音的新材料，隔日再听。")
        }
        return SkillLesson(
            minutes: 14,
            steps: [
                "3 分钟 · 回看原题和学生原答。" + cause,
                "5 分钟 · " + action,
                "6 分钟 · 合上解析，独立做一道未见同考点题。" + rule,
            ],
            example: example, transferCheck: "隔日再练，至少一次距最近订正或失误满 7 天。两个不同日期在不同材料上首次无提示答对且未猜答。" + rule,
            retry: "答错、猜对或使用提示时，记录误选依据，次日换材料再测。缺少合适材料时，按同考点选择已核真题或编写专项题，审核后补测。")
    }
}
