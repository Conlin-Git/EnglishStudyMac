import Foundation

/// Every proposal cites visible text in the current question. A cause stays a proposal until
/// the student or reviewer deliberately accepts it.
struct IntakeDiagnosis {
  var skill: String
  var evidence: String
  var possibleCause: String?
  var check: String

  static func suggest(for q: StudyQuestion) -> IntakeDiagnosis? {
    let prompt = q.prompt
    let key = resolved(q.answer, options: q.options)
    let response = resolved(q.studentAnswer, options: q.options)
    let observedError =
      q.manualWrong != false && !q.studentAnswer.isEmpty && !q.answer.isEmpty
      && (q.manualWrong == true || !q.accepts(q.studentAnswer))

    func make(_ skill: String, _ clue: String, _ candidate: String, _ check: String)
      -> IntakeDiagnosis
    {
      var evidence = clue
      if observedError {
        evidence += "。学生原答“" + excerpt(response) + "”，参考“" + excerpt(key) + "”"
      }
      return IntakeDiagnosis(
        skill: skill, evidence: evidence,
        possibleCause: observedError ? candidate : nil, check: check)
    }

    if q.kind.contains("听力") {
      if let clue = matched(
        #"\b(infer|inferred|imply|implies|implied|most likely)\b|推断|推知"#, prompt)
      {
        return make("听力推断", "听力题干出现“" + clue + "”", "没有结合说话人语气与上下文作判断", "请回听关键语句，说出哪些信息和语气支持你的判断。")
      }
      return nil
    }
    let reading = q.kind.contains("阅读") || q.kind == "其他"
    if reading {
      if let clue = matched(
        #"\b(can be inferred|may be inferred|can we infer|can you infer|infer from|can be implied|implies? that|most likely to agree|suggests? that)\b|可以推断|可以推知"#,
        prompt)
      {
        return make("阅读推断", "题干要求“\(clue)”", "未从文中线索推出选项结论", "请指出支持这个结论的原句，说明哪一步需要推断。")
      }
      if let clue = matched(
        #"\b(main idea|central idea|best title|mainly about|mainly discuss(?:es)?|main purpose|main point)\b|主旨大意|最佳标题"#,
        prompt)
      {
        return make("主旨概括", "题干要求“\(clue)”", "用一个局部细节概括了全文", "每个选项能覆盖几段内容？请用一句话概括全文。")
      }
      if let clue = matched(
        #"\b(closest in meaning|most nearly means|probably mean|most likely means|underlined (?:word|phrase|expression))\b|词义最接近"#,
        prompt)
      {
        return make("语境词义辨析", "题干出现“\(clue)”", "选词义时没有用前后句验证", "把两个词义分别代回原句，哪一个与前后文一致？")
      }
      let strong =
        #"\b(everyone|everybody|every|all|always|never|none|entirely|completely|totally|only|no one)\b"#
      let limited =
        #"\b(nearly all|almost all|most|some|many|nearly|almost|often|usually|sometimes|several|partly|partially|few)\b"#
      let materialClue =
        q.passage.components(separatedBy: CharacterSet(charactersIn: ".!?。！？\n"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { matched(limited, $0) != nil && $0.count < 240 }
        .map { "。材料中有“" + $0 + "”" } ?? ""
      // Check the matched answer pair first. Other distractors can reveal the skill but
      // cannot establish a scope-related cause for this student's answer.
      if let pair = scopePair(a: response, b: key, strong: strong, limited: limited),
        observedError
      {
        return make(
          "范围限定", "两个答案分别含“\(pair.0)”和“\(pair.1)”" + materialClue, "选项中的范围或程度词与原文不一致",
          "圈出原文数量词和指代对象，核实当时为什么选了这一项。"
        )
      }
      for option in q.options where option != key {
        if let pair = scopePair(a: option, b: key, strong: strong, limited: limited) {
          return IntakeDiagnosis(
            skill: "范围限定", evidence: "一个备选项含“\(pair.0)”，参考选项含“\(pair.1)”" + materialClue,
            possibleCause: nil,
            check: "对照原文核实两种表述是否仅在适用范围或程度上不同。")
        }
      }
      if let clue = matched(
        #"\b(according to (?:the |paragraph)|which (?:statement|detail) is supported|where (?:can|did|does|is)|what (?:does the passage say|did the survey show))\b|根据(?:文章|原文)"#,
        prompt)
      {
        return make("细节定位与同义改写", "题干要求“\(clue)”", "定位的信息与题干所问对象不一致", "请指出答案对应的原句，再解释选项怎样改写了原文。")
      }
    }

    if q.kind.contains("七选五") || q.kind.contains("完形") || q.kind.contains("语法") {
      let connectors =
        #"\b(however|instead|nevertheless|in contrast|on the other hand|therefore|moreover|for example)\b"#
      if let clue = matched(connectors, key) {
        return make("逻辑衔接", "参考答案中出现连接表达“\(clue)”", "句间逻辑关系判断有误", "给空格前后两句标出转折、举例或因果关系。")
      }
    }

    if q.kind.contains("语法") || matched(#"_{2,}.{0,28}\([A-Za-z]+\)"#, prompt) != nil {
      let forms = [response, key].map {
        $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
      }
      let agreement = [["is", "are"], ["was", "were"], ["has", "have"], ["does", "do"]]
      if agreement.contains(where: { pair in
        Set(forms) == Set(pair)
          || (pair.contains(forms[1]) && Set(q.options.map { $0.lowercased() }) == Set(pair))
      }) {
        return make("主谓一致", "单复数谓语形式与参考“\(excerpt(key))”可对照", "谓语形式与主语的数不一致", "圈出主语中心词，再核对谓语单复数。")
      }
      let form = key.lowercased()
      if let clue = matched(
        #"\b(since|by the time|yesterday|last (?:year|week|month)|so far|at that time)\b"#, prompt),
        matched(#"\b(?:was|were|did|had|has|have|went|saw|came|made|took|[a-z]+ed)\b"#, form) != nil
      {
        return make(
          "动词时态", "题干时间线索“\(clue)”，参考动词形式“\(excerpt(key))”", "动词时态与时间线索不一致", "在时间线上标出动作，再判断时态。")
      }
      if matched(#"^to\s+[a-z]+$"#, form) != nil
        || (form.hasSuffix("ing")
          && matched(#"\b(by|without|after|before|avoid(?:ed)?|enjoy(?:ed)?|keep)\s+_{2,}"#, prompt)
            != nil)
      {
        return make(
          "非谓语动词", "参考形式为“\(excerpt(key))”，题干含语法填空位置", "未按句子成分或搭配选择非谓语形式", "先标出谓语，再说明空格充当什么成分。")
      }
      if ["which", "who", "whom", "whose", "where", "when"].contains(form),
        let cue = matched(#"_{2,}"#, prompt)
      {
        return make("从句关系词", "空格“\(cue)”的参考答案为“\(form)”", "连接词与从句中缺少的成分不匹配", "把从句单独读一遍，核对缺少的成分或状语。")
      }
    }
    return nil
  }

  private static func matched(_ pattern: String, _ text: String) -> String? {
    guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive])
    else { return nil }
    return String(text[range])
  }
  private static func scopePair(a: String, b: String, strong: String, limited: String) -> (
    String, String
  )? {
    guard !a.isEmpty, !b.isEmpty, a != b else { return nil }
    // Treat "nearly all" as one restrictive phrase, not an absolute "all".
    func markers(_ s: String) -> (String?, String?) {
      let softened = s.replacingOccurrences(
        of: #"\b(nearly|almost) all\b"#, with: "", options: [.regularExpression, .caseInsensitive])
      return (matched(strong, softened), matched(limited, s))
    }
    let (as_, al) = markers(a)
    let (bs, bl) = markers(b)
    if let as_, let bl { return (as_, bl) }
    if let al, let bs { return (al, bs) }
    return nil
  }
  private static func resolved(_ raw: String, options: [String]) -> String {
    let val = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    if val.count == 1, let c = val.first, let idx = Array("ABCDEFG").firstIndex(of: c),
      options.indices.contains(idx)
    {
      return options[idx]
    }
    return raw
  }
  private static func excerpt(_ s: String) -> String {
    String(s.prefix(95)) + (s.count > 95 ? "…" : "")
  }
}
