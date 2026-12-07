import CryptoKit
import Foundation

/// Every item is a self-contained original exercise. Tags describe the reasoning needed to solve it.
struct OfflineExercise {
    let key: String
    let kind: String
    let tags: [String]
    let skill: String
    let passage: String
    let prompt: String
    let options: [String]
    let answer: String
    let reason: String

    func matches(_ mistake: StudyQuestion) -> Bool {
        // The built-in catalog contains reading and grammar exercises only.
        if StudyPlanner.isListening(mistake) || StudyPlanner.isWriting(mistake) { return false }
        let target = WeaknessAnalysis.skill(of: mistake) ?? ""
        // Interpreting a word in context and inferring someone's intention require different evidence.
        let wordMeaning = target.contains("词义推断")
        if wordMeaning || skill == "词义推断" { return wordMeaning && skill == "词义推断" }
        let term = target + " " + (mistake.causeConfirmed == true ? mistake.cause : "")
        return tags.contains { term.localizedCaseInsensitiveContains($0) }
    }

    func question(for mistake: StudyQuestion) -> StudyQuestion {
        var q = StudyQuestion()
        let bytes = Array(SHA256.hash(data: Data((mistake.id.uuidString + "/" + key).utf8)).prefix(16))
        q.id = UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
            ))
        q.kind = kind
        q.skill = skill
        q.passage = passage
        q.prompt = prompt
        q.options = options
        q.answer = answer
        q.explanation = reason
        q.origin = "原创"
        if key.hasPrefix("scope-") {
            q.sourceID = UUID(uuidString: "C84B39A3-FF45-45AC-AFDA-72D843178501")
        }
        q.parentID = mistake.id
        q.confirmed = true
        q.materialID = "offline." + key
        return q
    }

    static let all: [OfflineExercise] = {
        let scope = ["范围", "限定", "程度", "绝对化", "量词", "以偏概全"]
        let link = ["转折", "衔接", "逻辑关系", "篇章逻辑"]
        let paraphrase = ["同义", "改写", "信息定位", "细节理解", "细节定位"]
        let inference = ["推断", "推理", "言外之意"]
        let nonfinite = ["非谓语", "不定式", "分词", "动名词"]
        let tense = ["时态", "完成时", "过去时", "时态语态"]
        let agreement = ["主谓一致", "主谓搭配"]
        let context = ["语境", "上下文语义", "词义辨析", "完形语义"]
        func r(
            _ key: String, _ tags: [String], _ skill: String, _ passage: String, _ prompt: String,
            _ options: [String], _ answer: String, _ reason: String, kind: String = "阅读理解"
        ) -> OfflineExercise {
            .init(
                key: key, kind: kind, tags: tags, skill: skill, passage: passage, prompt: prompt,
                options: options, answer: answer, reason: reason)
        }
        func g(
            _ key: String, _ tags: [String], _ skill: String, _ prompt: String,
            _ answer: String, _ reason: String
        ) -> OfflineExercise {
            r(key, tags, skill, "根据句意，用括号中单词的正确形式填空。", prompt, [], answer, reason, kind: "语法填空")
        }
        return [
            r(
                "scope-library", scope, "范围限定",
                "Nearly all the students who replied to a library survey asked for longer opening hours. The librarian will ask the rest of the students before changing the timetable.",
                "Which claim does the survey support?",
                [
                    "Every student wants longer hours.", "Most respondents want longer hours.",
                    "The timetable has already changed.", "Students who did not reply prefer shorter hours.",
                ], "B", "who replied 限定样本，nearly all 可以概括为 most。A 扩大对象，C 混淆计划与事实，D 推测未回复者。"),
            r(
                "scope-bikes", scope, "范围限定",
                "In a two-week trial at one station, several commuters chose rental bikes on dry mornings. The city has yet to collect data from other stations.",
                "Which conclusion follows from the trial?",
                [
                    "The trial covered all stations.", "Rain never affects rental demand.",
                    "Some commuters at one station used rental bikes.", "Most commuters will stop using buses.",
                ], "C", "several、one station 和 on dry mornings 限定人数、地点和情境。原文仅支持部分通勤者曾租车。"),
            r(
                "scope-night", scope, "范围限定",
                "Museum tickets usually include the evening talk. On the first Friday of each month, however, visitors must book the talk separately.",
                "Who definitely needs a separate booking?",
                [
                    "A visitor attending the talk on the first Friday.", "Anyone visiting in the evening.",
                    "Every visitor during the first week.", "Anyone visiting on a Friday.",
                ], "A", "例外条件同时包含 first 和 Friday。B、C、D 都把例外的范围扩大了。"),
            r(
                "link-poster", link, "转折衔接",
                "Mira's poster had won praise for its colours. ___, the tiny lettering made it difficult to read from a distance.",
                "Choose the connector that best fits.", ["Similarly", "For example", "As a result", "However"], "D",
                "前句说配色获赞，后句指出不足，评价方向相反，构成转折。", kind: "篇章衔接"),
            r(
                "link-bird-v2", link, "转折衔接",
                "The class expected to see fewer bird species than usual after the storm. ___, they counted more species than on any previous visit.",
                "Choose the connector that best fits.", ["Instead", "Therefore", "Besides", "For instance"], "A",
                "预期与实际观察相反，用 Instead 引出实际结果。", kind: "篇章衔接"),
            r(
                "link-lamp", link, "转折衔接",
                "The old lamp was cheap to buy. ___, replacing its batteries every week made it expensive to use.",
                "Choose the connector that best fits.", ["Likewise", "Nevertheless", "For example", "Consequently"],
                "B", "购买成本低和使用成本高形成对照，Nevertheless 引出出乎预期的一面。", kind: "篇章衔接"),
            r(
                "gap-tree-photo", ["句间衔接", "篇章衔接", "篇章逻辑", "指代", "前后照应", "七选五"], "句间衔接",
                "For a class project, I photographed the same tree every Friday. In the first four photos the tree seemed to jump from left to right because I had stood in a different place each week. ___. From that mark, I could take every new photo from the same position. Then I could see which branches had really grown.",
                "Choose the sentence that fits the gap.",
                ["I marked the tallest branch in the first photo with a red arrow.",
                 "My teacher suggested taking pictures on sunny days.",
                 "I put a chalk cross on the pavement to show where to stand.",
                 "I printed the four photos and placed them in date order.",
                 "A new branch appeared near the top of the tree that week.",
                 "The tree stood beside a narrow path on the way to school.",
                 "My classmate offered to photograph a different tree."],
                "C", "空前的问题是每周站位不同。空后 From that mark 指一个人能站到的位置。C 的 chalk cross 同时解决问题并给出指代对象。A 虽有 marked，却标在照片上，人无法站到那里。D 只调整照片的顺序。", kind: "七选五单空巩固"),
            r(
                "gap-seed-labels", ["句间衔接", "篇章衔接", "篇章逻辑", "指代", "前后照应", "七选五"], "句间衔接",
                "In our school garden, each new plant had a paper label carrying its name. After a night of rain, the writing on several labels had disappeared. We could have bought waterproof labels, but the club had spent all its money. ___. The names on those stones were still easy to read after the next shower.",
                "Choose the sentence that connects the problem to its solution.",
                ["Several plants grew faster after the shower.",
                 "We ordered another packet of the same paper labels.",
                 "Our teacher asked us to compare the shapes of the leaves.",
                 "The garden shop sold name tags in three sizes.",
                 "So we painted the plant names on flat stones we found by the path.",
                 "We read the names aloud before our class went home.",
                 "Some names had been written in pencil and others in ink."],
                "E", "空前给了两个限制：标签要耐雨，而且社团已没有经费。E 用捡来的石头做标签，those stones 正好回指 flat stones。B 无法解决字迹遇雨消失，D 也没交代石头从何而来。", kind: "七选五单空巩固"),
            r(
                "detail-repair", paraphrase, "细节同义改写",
                "At the repair café, volunteers show visitors how to fix broken objects. Visitors do the work themselves while a volunteer looks on.",
                "What do volunteers usually do?",
                [
                    "Replace damaged goods.", "Work without visitors.", "Offer guidance during repairs.",
                    "Sell tools to beginners.",
                ], "C", "show visitors how 和 looks on 表明志愿者指导来访者亲手修理。"),
            r(
                "detail-route", paraphrase, "细节同义改写",
                "For the first month, tickets for the new bus route cost nothing. Passengers are asked to record where they get on and off so planners can adjust the stops.",
                "Why are passengers asked to record their journeys?",
                [
                    "To calculate ticket refunds.", "To help improve the stop locations.",
                    "To identify passengers without tickets.", "To advertise the free month.",
                ], "B", "so 引出的目的 adjust the stops 对应 improve the stop locations。"),
            r(
                "detail-garden", paraphrase, "细节同义改写",
                "Garden members can borrow tools on Saturdays. To keep equipment available for others, every item must be back before the gate closes that day.",
                "Which rule applies to borrowed tools?",
                [
                    "Use them only outside the garden.", "Reserve them a week ahead.",
                    "Buy new ones if they get dirty.", "Return them on the day of borrowing.",
                ], "D", "that day 指前文的借用日，before the gate closes 说明当天必须归还。"),
            r(
                "infer-map", inference, "推理判断",
                "As the group set out, Lena checked her paper map twice and slipped a spare copy into her bag. On their last walk, a dead phone had left them guessing at a fork.",
                "What can be inferred about Lena?",
                [
                    "She dislikes all technology.", "She is taking precautions after an earlier problem.",
                    "She wants the group to travel more slowly.", "She has never walked this route.",
                ], "B", "上次手机没电加上这次准备两份纸质地图，支持她为了避免重蹈覆辙而提前准备。"),
            r(
                "infer-bell", inference, "推理判断",
                "When the repaired school bell rang, Mr Li paused outside the workshop. He recorded the sound and sent it to the retired caretaker who had taught him to mend it.",
                "What does Mr Li's action most likely show?",
                [
                    "He needs permission to ring the bell.", "The sound has become a distraction.",
                    "He wishes to share the result with his former teacher.", "He believes the bell is still broken.",
                ], "C", "他把成功修复的声音分享给教过自己的人，支持分享成果的意图。"),
            r(
                "infer-notes", inference, "推理判断",
                "At the first meeting, Jo spoke for almost the entire hour. At the second, she opened a notebook, asked a short question, and spent most of the time writing down others' comments.",
                "What change does Jo show?",
                [
                    "She is making more room for other people's ideas.", "She no longer understands the topic.",
                    "She plans to cancel the next meeting.", "She is trying to finish the meeting early.",
                ], "A", "从长时间发言转为提问和记录他人意见，可以推出她更重视倾听。"),
            r(
                "word-sparse", ["词义推断"], "词义推断",
                "At the concert, the audience in the front rows sat shoulder to shoulder. Farther back, however, the audience was sparse. I could spread my coat over three empty seats beside me without getting in anyone’s way.",
                "What does the word ‘sparse’ mean here?",
                ["Very excited.", "Thinly scattered.", "Closely packed.", "Ready to leave."],
                "B", "however 提示前后对照，前排肩挨肩，后排却有连续的空位。这两条线索说明 sparse 在这里表示人少而分散。C 描述前排；A 和 D 都需要关于观众心情或打算的额外证据。"),
            r(
                "word-diversion", ["词义推断"], "词义推断",
                "A fallen tree blocked the main track to the campsite. Our guide showed us a diversion: we would follow a narrow path around the pond, then join the main track again beyond the fallen tree.",
                "What does the word ‘diversion’ mean here?",
                ["A warning about the weather.", "A place for a short rest.",
                 "A delay at the end of a trip.", "A different route around an obstacle."],
                "D", "冒号后的文字解释了 diversion 的具体走法：绕过池塘，再回到原路。把 D 的 a different route 代回原句，走法仍讲得通。C 的 delay 只表示耽搁，无法解释这条可走的路线。"),
            g(
                "nf-purpose", nonfinite, "非谓语动词",
                "The team set off at dawn in order ___ (reach) the village before noon.", "to reach",
                "in order to do 表示目的，不定式的逻辑主语是 the team。"),
            g(
                "nf-enjoy", nonfinite, "非谓语动词",
                "At the weekend, my grandfather enjoys ___ (repair) old clocks in his workshop.", "repairing",
                "enjoy 后接动名词作宾语；repair 的动名词为 repairing。"),
            g(
                "nf-built-v2", nonfinite, "非谓语动词",
                "Fill the gap with one word. The wooden bridge, ___ (build) in 1980, is still used by local farmers.",
                "built",
                "桥与建造是被动关系；主句已有谓语 is used，空格用过去分词作修饰成分。"),
            r(
                "tense-left-v2", tense, "谓语时态",
                "We reached the station at nine yesterday. The last bus departed at eight. By the time we reached the station, it ___ an hour earlier.",
                "Which verb form best expresses the order of the two past events?",
                ["leaves", "has left", "had left", "will leave"], "C", "八点发车早于九点到站；四个选项中 had left 能表示相对过去的先后关系。",
                kind: "语法选择"),
            g(
                "tense-visit-v2", tense, "谓语时态",
                "Fill the gap with one word. Last Saturday, I ___ (visit) a small farm to learn about local crops.",
                "visited",
                "Last Saturday 是明确的过去时间，visit 的过去式是 visited。"),
            g(
                "tense-known", tense, "谓语时态",
                "The guide and I are still friends today. We ___ (know) each other since primary school.", "have known",
                "since primary school 和现在仍是朋友表明状态持续至今，主语 we 配 have known。"),
            g(
                "agree-label-v2", agreement, "主谓一致",
                "Use the simple present. Each of these jars ___ (have) a label showing the date.", "has",
                "主语中心词 Each 为单数，现在时谓语用 has。"),
            g(
                "agree-notes-v2", agreement, "主谓一致",
                "Use the simple present. The notes on the desk ___ (belong) to the school librarian.",
                "belong", "主语中心词 notes 是复数；on the desk 是介词短语。"),
            g(
                "agree-key-v2", agreement, "主谓一致",
                "Use the simple present. The key to the two side doors ___ (be) on the top shelf now.", "is",
                "主语中心词 key 是单数，now 提示现在状态。"),
            r(
                "agree-list", agreement, "主谓一致",
                "A visitor cannot find the opening times for the sports clubs. A volunteer points at a sheet by the entrance and says, “The list of clubs ___ the opening time for each one.”",
                "Which word completes the volunteer’s reply?",
                ["give", "giving", "gives", "given"], "C",
                "先找是谁提供时间：the list。of clubs 说明清单列的内容，clubs 不决定谓语的数。句子需要限定谓语，单数主语在这里配 gives。A 被近处的复数 clubs 干扰，B、D 都不能单独充当本句谓语。", kind: "语法选择"),
            r(
                "agree-boxes", agreement, "主谓一致",
                "A shop assistant is looking at a delivery that has just arrived. She points to two boxes and says, “The boxes beside the counter ___ full of fresh fruit.”",
                "Which word completes the assistant’s description?",
                ["is", "being", "be", "are"], "D",
                "被描述的是两只箱子。beside the counter 说明位置，counter 是介词的宾语。主语 boxes 是复数，D 的 are 能作谓语。若选 A，可划掉地点短语再读 The boxes are full。", kind: "语法选择"),
            r(
                "context-borrow", context, "上下文语义",
                "I had forgotten my umbrella. As I stood by the door watching the downpour, a colleague held out hers and said I could ___ it until tomorrow.",
                "Choose the best word.", ["buy", "borrow", "lose", "hide"], "B",
                "until tomorrow 表明是暂时使用同事的伞，borrow 符合语境。", kind: "完形填空"),
            r(
                "context-trail", context, "上下文语义",
                "The trail disappeared under fresh snow. Rather than guess which way to go, the hikers ___ their steps to the last visible sign.",
                "Choose the best word.", ["counted", "quickened", "retraced", "measured"], "C",
                "返回上一个标志处意味着沿原路折返，retraced their steps 与语境对应。", kind: "完形填空"),
            r(
                "context-seed", context, "上下文语义",
                "For weeks the soil looked empty. Then a tiny green shoot appeared, and our doubts gave way to ___.",
                "Choose the best word.", ["relief", "confusion", "boredom", "regret"], "A", "看见新芽消除了担忧，relief 表示如释重负。",
                kind: "完形填空"),
            r(
                "reading-seed-trial", scope, "范围限定",
                "When the school gardening club received a packet of old bean seeds, Mei suggested testing them before ordering more. She placed twenty seeds from the top of the packet on a damp towel. After a week, sixteen had produced shoots. A friend proposed planting the rest straight away. Mei pointed out that the seeds at the bottom had been sitting against a wet corner of the packet. She set those aside for a second test.",
                "Which statement could Mei put in her report after the first week?",
                ["Sixteen seeds from the bottom of the packet grew shoots.",
                 "Four fifths of the seeds in the whole packet could still grow.",
                 "Most of the seeds in the first test produced shoots.",
                 "The wet corner prevented the remaining seeds from growing."],
                "C", "找到第一周实际检验的对象：来自袋子上层的二十粒种子。十六粒发芽，支持 C 的 most。A 换了取样位置；B 把样本比例推广到整袋；D 把尚待验证的猜想写成原因。"),
            r(
                "reading-box-return", inference, "推理判断",
                "At a village shop, customers could take their purchases home in a reusable box and return it a week later. At first, many boxes stayed in people's kitchens. The shopkeeper thought customers had forgotten them. Then a customer told her, 'I pass your door on my way to work, but the shop is still closed.' The shopkeeper put a return bin outside. By the end of the month, the same boxes were making several trips each week.",
                "What does the change after the bin was installed suggest?",
                ["Making returns fit customers' routines helped the boxes circulate.",
                 "Most customers needed a reminder about the one-week limit.",
                 "The shop started selling more goods to people on their way to work.",
                 "Customers preferred collecting boxes before the shop opened."],
                "A", "上班时店未开门，室外箱让顾客经过就能归还。前后两处证据支持 A。B 把店主最初的猜测当成调查结论；C 加入了销量；D 把归还换成领取。"),
            r(
                "cloze-programme", context, "上下文语义",
                "Ten minutes before our school play, I noticed that the printed programme listed the wrong actor for the lead role. It was too late to print new copies. I took a pen and started changing the name on each one. At first I thought I could ___ the mistake alone. Then I saw the queue at the door and handed pens to three friends.",
                "Choose the word that best fits the narrator's actions.",
                ["hide", "correct", "repeat", "explain"], "B",
                "空格前 changing the name 表明在更正印刷错误，空格后请同学拿笔帮忙，改变的是人数，动作仍是 correct。hide 是遮掩，repeat 是重复，explain 是解释，均不符合改名字的动作。", kind: "完形填空"),
        ]
    }()
}
