import Foundation

/// Prompts only. Examples never enter a student's record or grading.
struct CorrectionGuide: Equatable {
  let evidence: String
  let action: String
  let example: String

  static func forQuestion(_ question: StudyQuestion) -> Self {
    let kind = question.kind
    let skill = WeaknessAnalysis.skill(of: question) ?? ""
    if StudyPlanner.isListening(question) {
      return Self(
        evidence: "重听决定答案的几秒。记下谁说了什么，或哪一处仍听不清。",
        action: "下次听到改口、否定或说话人变化时，你会怎样记下来？",
        example: "我记住了 Friday，漏听了后面的 actually, Saturday。下次听见改口，我会划掉前一个日期，记下最后确认的日期。")
    }
    if kind.contains("续写") {
      return Self(
        evidence: "摘出原文或段首句的一处线索，再写出你的续写在哪一句接上或偏离了它。",
        action: "下次落笔前，你会拿哪条原文线索检查人物的下一个动作？",
        example: "原文写 Leo 怕水，我却让他直接跳进河里。下次动笔前，我会给关键动作补一句人物愿意这样做的理由。")
    }
    if StudyPlanner.isWriting(question) {
      return Self(
        evidence: "从任务要求或老师批注中挑一处，写出对应的原句、遗漏的要点或自己的改写。",
        action: "交卷前，你会怎样对照读者、目的和任务要点逐句检查？",
        example: "题目要我询问报名期限，我只写了 I want to join. 我会补上 Could you tell me when registration closes? 下次先在草稿上勾出每个要点对应的句子。")
    }
    if kind.contains("衔接") && question.prompt.localizedCaseInsensitiveContains("choose the connector") {
      return Self(
        evidence: "把空格两边各缩成一句。后句是顺着前句、与它相反，还是交代例子或结果？",
        action: "下次先用中文说清前后关系，再回选项找表达这个关系的连接词。",
        example: "The room was small. However, it was bright. 第二句补了一个优点，与前句的不足形成对照。")
    }
    if kind.contains("七选") || kind.contains("衔接") {
      return Self(
        evidence: "把备选句放回空里。写出空前或空后的一个词，并说明它与备选句怎样接上。",
        action: "下次选句前，你会怎样用上下两句检验指代、转折或递进关系？",
        example: "空后写 These repairs，我选的句子却只介绍票价。下次看见 these，我先回前一句找它指的具体事物。")
    }
    if kind.contains("完形") {
      return Self(
        evidence: "摘出前后文中决定词义或搭配的线索。把两个容易混淆的词放回去，哪个更合语境？",
        action: "下次看选项前，你会用哪条线索预判空里要表达的意思？",
        example: "原句是 We ___ our pace to catch the last bus. 我选了 slowed，漏看了赶末班车这个目的。下次先圈出人物为什么这么做，再选与目的相符的动词。")
    }
    if kind.contains("语法") {
      if skill.contains("非谓语") {
        return Self(
          evidence: "先找主句的谓语，再看空格受哪个词支配。是固定搭配、表达目的，还是在修饰名词？",
          action: "下次先划出管这个空的词或已有谓语，再解释为什么用这个形式。",
          example: "Mia avoided opening the door. 我写了 to open，却漏看了 avoided。下次我把 avoid 和它后面的 -ing 形式连起来读。")
      }
      if skill.contains("时态") {
        return Self(
          evidence: "原句把观察点放在什么时候？抄下能确定先后、持续或结束的词。",
          action: "下次先标出叙述的时间点，再画出空格动作发生的时间。",
          example: "When I called, the film had already started. 电话打过去时电影已经开场。下次我会给两个动作排先后，再决定时态。")
      }
      if skill.contains("主谓一致") {
        return Self(
          evidence: "写下真正作主语的词和完整谓语。哪一个靠近空格的名词容易干扰判断？",
          action: "下次先括起修饰语，把主语中心词与谓语连线，再核对单复数。",
          example: "The box of old photos was heavy. 我跟着 photos 误用了 were。括起 of old photos 后，主语 box 和 was 就对上了。")
      }
      return Self(
        evidence: "把空格和它依赖的词抄在一起，写清句子成分、时间线索或搭配怎样决定填法。",
        action: "遇到相似的空，你准备先标出什么，再检查哪一种形式？",
        example: "The box of old photos was heavy. 我跟着 photos 误用了 were。下次先圈主语中心词，再核对谓语的单复数。")
    }
    if kind.contains("阅读") {
      if skill.contains("词义推断") {
        return Self(
          evidence: "写下目标词，抄出附近解释它的一处对照、例子或结果。按这条线索，它在这里是什么意思？",
          action: "下次先用自己的话猜一个临时释义，再代回原句读一遍。",
          example: "The lights grew dim. I could hardly see my notes. 后一句让我猜 dim 是昏暗的，把这个意思放回第一句也说得通。")
      }
      if skill.contains("推理") || skill.contains("推断") {
        return Self(
          evidence: "摘出支持推断的细节。原文允许推到哪一步？最像的另一个选项又多假设了什么？",
          action: "下次先写出人物做了什么，再给自己的推断找一句原文依据。",
          example: "Ben checked the address twice before leaving. 我能说他想确认地址；只凭这句还看不出他以前一定走错过。")
      }
      return Self(
        evidence: "摘出能支持答案的词句。最容易混淆的选项改动了人群、时间、态度还是结论？",
        action: "下次怎样用原文检验一个看似合理的选项？写一个能在卷上做的动作。",
        example: "原文是 some evening classes，我把它读成了所有课程。下次先圈原文的范围词，再与选项逐字对照。")
    }
    return Self(
      evidence: "写下一条让你改变判断的线索，也可以写自己还卡在哪一步。",
      action: "换一道题时，你会先做哪个动作？写到别人能看出你做了这一步。",
      example: "我能找到题干中的人名，却混淆了是谁提出建议。下次先在两个名字旁分别写出他们做的事。")
  }
}
