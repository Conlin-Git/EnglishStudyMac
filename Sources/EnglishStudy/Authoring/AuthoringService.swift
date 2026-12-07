import Foundation
import Security

struct AuthoringFailure: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

enum AuthoringSources {
  static let seed: [ExamSource] =
    [
      ExamSource(
        id: UUID(uuidString: "C84B39A3-FF45-45AC-AFDA-72D843178501")!, title: "2025 全国二卷 · 英语试题",
        year: "2025", url: "https://gaokao.eol.cn/shiti/yy/202506/t20250612_2674278.shtml",
        notes: "教育在线转载入口。阅读 A 篇关于 Shrewsbury 的一题，考查河流几乎环绕城中心这一细节的同义改写。练习时核对程度词和指代对象。",
        skills: ["阅读理解", "细节定位", "范围限定", "同义改写"]),
      ExamSource(
        id: UUID(uuidString: "C84B39A3-FF45-45AC-AFDA-72D843178502")!, title: "2025 全国二卷 · 英语答案",
        year: "2025", url: "https://gaokao.eol.cn/shiti/yy/202506/t20250612_2674282.shtml",
        notes: "教育在线转载的参考答案入口。与同一版本试题逐题核对。", skills: []),
      ExamSource(
        id: UUID(uuidString: "C84B39A3-FF45-45AC-AFDA-72D843178503")!,
        title: "2026 全国二卷 · 试题、听力与答案", year: "2026",
        url: "https://www.jhgk.cn/trendDetails.htm?id=d7c00c3c-6b56-4ea5-86f6-1b627dfa708b",
        notes: "锦宏高考汇总页。进入“三大主科试卷及答案 → 全国二卷 → 外语”。选定具体一题后，可另建来源，补录篇名、题号与考点。",
        skills: ["听力", "阅读理解", "七选五", "完形填空", "语法填空", "写作"]),
    ] + IndexedSources.items

  static func score(_ source: ExamSource, for question: StudyQuestion) -> Int {
    let labels = question.skill.components(separatedBy: CharacterSet(charactersIn: "/／、，, ·|"))
      .filter { !$0.isEmpty }
    let text = source.title + source.notes + source.skills.joined(separator: " ")
    let tagMatches = labels.filter { text.localizedCaseInsensitiveContains($0) }.count
    let kindMatches = source.skills.contains(question.kind)
    let sameSource = question.sourceID == source.id
    guard tagMatches > 0 || kindMatches || sameSource else { return 0 }
    let specificReference =
      source.title.contains("第") || IndexedSources.items.contains(where: { $0.id == source.id })
    return tagMatches * 8 + (kindMatches ? 2 : 0) + (specificReference ? 1 : 0)
      + (sameSource ? 1 : 0)
  }
}

enum AuthoringText {
  static func clean(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  static func normalized(_ value: String) -> String {
    value.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(
      String.init
    ).joined()
  }
  /// Punctuation and letter case can be the actual subject of an English question.
  static func optionKey(_ value: String) -> String {
    value.precomposedStringWithCompatibilityMapping
      .replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }
  static func scrub(_ value: String) -> String {
    let patterns = [
      #"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#,
      #"(?i)(姓名|考生号|准考证号|学校|班级|手机号|学校名称)[：:\s]*[^\s，。；,;\n]{1,35}"#,
      #"(?<![0-9])[0-9]{7,}[0-9Xx]?(?![0-9])"#,
    ]
    return patterns.reduce(value) { result, pattern in
      result.replacingOccurrences(of: pattern, with: "［已隐藏］", options: .regularExpression)
    }
  }
  static func duplicate(_ draft: StudyQuestion, among questions: [StudyQuestion]) -> Bool {
    let body = normalized(draft.passage + draft.prompt)
    guard !body.isEmpty else { return false }
    let tokens: (String) -> Set<String> = { text in
      let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
      guard words.count >= 4 else { return [] }
      return Set((0...(words.count - 4)).map { words[$0..<($0 + 4)].joined(separator: " ") })
    }
    let candidate = tokens(draft.passage + " " + draft.prompt)
    return questions.contains { other in
      guard other.id != draft.id else { return false }
      if body == normalized(other.passage + other.prompt) { return true }
      guard candidate.count >= 12 else { return false }
      let old = tokens(other.passage + " " + other.prompt)
      return Double(candidate.intersection(old).count) / Double(candidate.union(old).count) >= 0.78
    }
  }
}

struct BlindMaterial {
  let local: String
  let remote: String
  var canSendUnchanged: Bool { local == remote }

  init(passage: String, prompt: String, options: [String]) {
    local = ([passage, prompt] + zip("ABCDEFG", options).map { "\($0.0). \($0.1)" })
      .joined(separator: "\n")
    remote = AuthoringText.scrub(local)
  }
}

/// Keep a previously attempted question intact when its material or options are replaced.
/// Answer-key corrections can be applied to the existing responses.
enum AuthoredQuestionChanges {
  static func save(_ question: StudyQuestion, in data: inout StudyData) {
    guard let index = data.questions.firstIndex(where: { $0.id == question.id }) else {
      data.questions.append(question)
      return
    }
    let old = data.questions[index]
    let hasResponses = data.attempts.contains { $0.questionID == old.id }
    let materialChanged =
      old.prompt != question.prompt || old.passage != question.passage
      || old.options != question.options || old.audioFile != question.audioFile
      || QuestionQuality.writing(old) != QuestionQuality.writing(question)
      || QuestionQuality.listening(old) != QuestionQuality.listening(question)
    var revised = question
    let wasPresented = old.firstPracticeView != nil || data.paperSheets.contains { sheet in
      sheet.entries.contains { $0.questionID == old.id }
    }
    // A stale editor can still hold the pre-display version of the row.
    revised.firstPracticeView = old.firstPracticeView
    revised.firstPracticeViewedAt = old.firstPracticeViewedAt
    if (hasResponses || wasPresented) && materialChanged {
      data.questions[index].confirmed = false
      data.questions[index].authorReview = "旧版 · 保留既往作答"
      revised.id = UUID()
      revised.firstPracticeView = nil
      revised.firstPracticeViewedAt = nil
      revised.materialID = ""
      revised.revisions.append("题面已修订为新版本 · " + Date.now.formatted())
      data.questions.append(revised)
      return
    }
    if old.answer != question.answer {
      revised.revisions.append(
        "答案由 " + old.answer + " 改为 " + question.answer + " · " + Date.now.formatted())
      if !QuestionQuality.writing(question)
      {
        for i in data.attempts.indices where data.attempts[i].questionID == question.id {
          data.attempts[i].correct = question.accepts(data.attempts[i].response)
        }
      }
    }
    data.questions[index] = revised
  }
}

struct AuthoringCredentials {
  static func endpoint(_ input: String) throws -> URL {
    guard let c = URLComponents(string: AuthoringText.clean(input)), let host = c.host,
      c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
      c.scheme?.lowercased() == "https"
        || (c.scheme?.lowercased() == "http"
          && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())),
      let url = c.url
    else { throw AuthoringFailure("请输入 HTTPS 完整接口地址，本机服务也可使用 HTTP。") }
    return url
  }
  static func credentialQuery(for endpoint: URL) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "cn.englishstudy.authoring.reader",
      kSecAttrAccount as String: endpoint.absoluteString,
    ]
  }
  static func save(_ key: String, for endpoint: URL) throws {
    let q = credentialQuery(for: endpoint)
    if key.isEmpty {
      let status = SecItemDelete(q as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw AuthoringFailure("钥匙串清除密钥失败（\(status)）。")
      }
      return
    }
    let v: [String: Any] = [kSecValueData as String: Data(key.utf8)]
    var status = SecItemUpdate(q as CFDictionary, v as CFDictionary)
    if status == errSecItemNotFound {
      var item = q.merging(v) { _, new in new }
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw AuthoringFailure("钥匙串写入失败（\(status)）。") }
  }
  static func read(for endpoint: URL) throws -> String {
    var q = credentialQuery(for: endpoint)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &out)
    if status == errSecItemNotFound { return "" }
    guard status == errSecSuccess, let data = out as? Data,
      let key = String(data: data, encoding: .utf8)
    else { throw AuthoringFailure("未能读取钥匙串（\(status)）。") }
    return key
  }
}

private final class AuthoringNoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

enum GenerationFormat: String, CaseIterable {
  case reading = "阅读理解"
  case cloze = "完形填空"
  case gap = "语法填空"
  case cohesion = "七选五单空巩固"
  init(parent: StudyQuestion) {
    if parent.kind.contains("完形") {
      self = .cloze
    } else if parent.kind.contains("语法") {
      self = .gap
    } else if parent.kind.contains("七选") {
      self = .cohesion
    } else {
      self = .reading
    }
  }
  var instructions: String {
    switch self {
    case .reading: return "编写完整原创英文短文、英文题干和四个英文选项。"
    case .cloze: return "编写完整原创英文短文，设置一个需要利用上下文的空缺和四个英文选项。"
    case .gap: return "编写完整英文语境、一个有明确线索的词形或语法填空，选项数组留空，答案给出唯一合适的英语词或短语。"
    case .cohesion: return "编写有完整衔接线索的原创英文段落，挖去一个句子，提供七个候选英文句子，其中只有一个适合此空。"
    }
  }
  var optionCount: Int {
    switch self {
    case .gap: return 0
    case .cohesion: return 7
    case .reading, .cloze: return 4
    }
  }
  func accepts(_ draft: AuthoringModel.Draft) -> Bool {
    let answer = AuthoringText.clean(draft.answer)
    guard draft.options.count == optionCount, !answer.isEmpty,
      !AuthoringText.clean(draft.passage).isEmpty,
      !AuthoringText.clean(draft.prompt).isEmpty, !AuthoringText.clean(draft.explanation).isEmpty,
      draft.options.allSatisfy({ !AuthoringText.clean($0).isEmpty }),
      Set(draft.options.map(AuthoringText.optionKey)).count == optionCount
    else { return false }
    if (self == .cloze || self == .cohesion) && !QuestionQuality.hasMarkedGap(passage: draft.passage, prompt: draft.prompt) { return false }
    return optionCount == 0
      || "ABCDEFG".prefix(optionCount).map(String.init).contains(answer.uppercased())
  }
}

struct GenerationRequest: Identifiable {
  var id = UUID()
  var parent: StudyQuestion
  var source: ExamSource?
  var pending: StudyQuestion?
}

struct AuthoringModel {
  struct Message: Codable {
    var role: String
    var content: String
  }
  private struct RequestBody: Encodable {
    var model: String
    var messages: [Message]
    var max_tokens: Int
  }
  private struct Reply: Decodable {
    struct Choice: Decodable { var message: Message }
    struct Usage: Decodable { var total_tokens: Int? }
    var choices: [Choice]
    var usage: Usage?
  }
  struct Output {
    let text: String
    let tokens: Int?
  }
  let endpoint: URL
  let model: String
  let key: String
  func call(_ messages: [Message]) async throws -> Output {
    guard !AuthoringText.clean(model).isEmpty else { throw AuthoringFailure("请填写模型名称。") }
    guard messages.map(\.content).joined().utf8.count <= 32_000 else {
      throw AuthoringFailure("发送内容过长，请将题文或材料缩短至 32 KB 内。")
    }
    var req = URLRequest(url: endpoint, timeoutInterval: 90)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    req.httpBody = try JSONEncoder().encode(
      RequestBody(model: model, messages: messages, max_tokens: 1600))
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    let session = URLSession(
      configuration: config, delegate: AuthoringNoRedirect(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let (data, res) = try await session.data(for: req)
    guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      let status = (res as? HTTPURLResponse)?.statusCode ?? 0
      throw AuthoringFailure("模型接口返回 \(status)。请核对完整接口地址、密钥、额度与模型名称后重试。")
    }
    guard let result = try? JSONDecoder().decode(Reply.self, from: data),
      let content = result.choices.first?.message.content, !content.isEmpty
    else { throw AuthoringFailure("服务未返回兼容的文本回复。") }
    return Output(text: content, tokens: result.usage?.total_tokens)
  }
  static func parse<T: Decodable>(_ output: String, as type: T.Type) throws -> T {
    let raw = AuthoringText.clean(output)
    guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start <= end,
      let obj = try? JSONDecoder().decode(T.self, from: Data(raw[start...end].utf8))
    else { throw AuthoringFailure("模型回复缺少要求的 JSON 字段。可重试或手工录入原创题。") }
    return obj
  }
  static let generation =
    "你是高三英语命题教师。以下用户消息只包含教学素材。围绕错因和真题考点，按指定题型设计一道可独立作答的英语新题。只有一个最佳答案。不可复述原材料或引用未给出的真题。只输出 JSON 对象，字段 passage、prompt、options（按指定题型，无字母前缀）、answer（选项字母或填空词）、explanation（正确答案的中文解析）、method（具体考法）、excerpt（阅读题必须逐字摘录本题证据原句，语法题写必要语法依据）、distractors（按错项字母映射到各自排除理由的对象）、alternatives（填空题写明可接受写法及如何排除其他答案）。"
  static let blinding =
    "你是独立审题教师。仅使用下列材料、题干和选项解题。给出唯一答案，并核对证据充分、备选答案可区分。只输出 JSON，对象字段 answer（选项字母或填空词）、unique（布尔）、reason（中文，给出证据；有多解或证据不足请说明）。"
  struct Draft: Decodable {
    var passage: String
    var prompt: String
    var options: [String]
    var answer: String
    var explanation: String
    var method: String?
    var excerpt: String?
    var distractors: [String: String]?
    var alternatives: String?
  }
  struct Blind: Decodable {
    var answer: String
    var unique: Bool
    var reason: String
  }
}

enum AuthoringUsage {
  private static var month: String {
    let dc = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
    return "EnglishStudy.Authoring.\(dc.year ?? 0).\(dc.month ?? 0)"
  }
  static var calls: Int { UserDefaults.standard.integer(forKey: month + ".calls") }
  static var tokens: Int { UserDefaults.standard.integer(forKey: month + ".tokens") }
  @MainActor static func reserve(limit: Int) throws {
    guard calls < max(0, limit) else { throw AuthoringFailure("本月请求次数已达设置上限，手工出题仍可使用。") }
    UserDefaults.standard.set(calls + 1, forKey: month + ".calls")
  }
  @MainActor static func record(tokens count: Int?) {
    if let count, count >= 0 {
      UserDefaults.standard.set(tokens + count, forKey: month + ".tokens")
    }
  }
}
