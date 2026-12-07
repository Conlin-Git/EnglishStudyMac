import Foundation

/// Evidence of a new passage uses the text the learner saw, its explicit source grouping,
/// and, for vocabulary exercises, the tested word. Option letters carry no lexical meaning.
struct StudyMaterial {
    let aliases: Set<String>
    let body: String
    let shingles: Set<String>

    static func normalized(_ s: String) -> String {
        s.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en")
        )
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    init(_ q: StudyQuestion) {
        let boilerplate = [
            "根据句意", "阅读以下", "阅读下列", "用括号", "用所给", "fill in the blank", "use the correct form", "complete the sentence",
        ]
        var lines = q.passage.components(separatedBy: .newlines).filter { !Self.normalized($0).isEmpty }
        if let first = lines.first, boilerplate.contains(where: { Self.normalized(first).hasPrefix($0) }) {
            lines.removeFirst()
            if let split = first.rangeOfCharacter(from: CharacterSet(charactersIn: "。！？.")) {
                let rest = String(first[split.upperBound...])
                if !Self.normalized(rest).isEmpty { lines.insert(rest, at: 0) }
            }
        }
        let passage = Self.normalized(lines.joined(separator: " "))
        body = passage.isEmpty ? Self.normalized(q.prompt) : passage
        var keys: Set<String> = ["question/" + q.id.uuidString]
        if !body.isEmpty { keys.insert("body/" + body) }
        if !q.materialID.isEmpty {
            let id = q.materialID
            keys.insert("source/" + id)
            if id.hasPrefix("offline.") {
                keys.insert(
                    "edition/" + id.replacingOccurrences(of: #"-v[0-9]+$"#, with: "", options: .regularExpression))
            }
        }
        if let audio = q.audioFile, StudyPlanner.isListening(q) { keys.insert("audio/" + audio) }
        if let word = Self.lexicalTarget(q) { keys.insert("word/" + word) }
        aliases = keys
        let tokens = body.split(separator: " ")
        if tokens.count >= 12 {
            shingles = Set((0...(tokens.count - 4)).map { tokens[$0..<($0 + 4)].joined(separator: " ") })
        } else {
            shingles = []
        }
    }

    static func lexicalTarget(_ q: StudyQuestion) -> String? {
        let descriptor = q.kind + " " + q.skill
        guard ["词义", "词汇", "词形", "搭配", "拼写", "上下文语义", "动词变形", "非谓语", "主谓一致", "时态"].contains(where: descriptor.contains)
        else { return nil }
        let bracketed = try? NSRegularExpression(pattern: #"[(（]([A-Za-z]+(?:[- ][A-Za-z]+){0,2})[)）]"#)
        let text = q.prompt as NSString
        if let match = bracketed?.firstMatch(in: q.prompt, range: NSRange(location: 0, length: text.length)) {
            return normalized(text.substring(with: match.range(at: 1)))
        }
        let quoted = try? NSRegularExpression(
            pattern: #"(?:word|phrase)\s+[“\"‘']([a-zA-Z]+(?: [a-zA-Z]+){0,2})[”\"’']"#, options: .caseInsensitive)
        if let m = quoted?.firstMatch(in: q.prompt, range: NSRange(location: 0, length: text.length)) {
            return normalized(text.substring(with: m.range(at: 1)))
        }
        let key = q.answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var target = q.answer.components(separatedBy: "|").first ?? ""
        if !q.options.isEmpty {
            guard let scalar = key.unicodeScalars.first, key.count == 1, scalar.value >= 65 else { return nil }
            let i = Int(scalar.value) - 65
            guard q.options.indices.contains(i) else { return nil }
            target = q.options[i]
        }
        let value = normalized(target)
        guard !value.isEmpty, value.count > 1, value.split(separator: " ").count <= 3,
            value.contains(where: { $0.isASCII && $0.isLetter })
        else { return nil }
        return value
    }
    static func itemKey(_ q: StudyQuestion) -> String {
        let context = StudyMaterial(q).body
        return [context, normalized(q.prompt), q.options.map(normalized).sorted().joined(separator: "/")].joined(
            separator: "|")
    }
}

struct MaterialHistory {
    private var seen = Set<String>()
    private var passages = [Set<String>]()
    private var shingleIndex = [String: [Int]]()
    func contains(_ m: StudyMaterial) -> Bool {
        if !seen.isDisjoint(with: m.aliases) { return true }
        guard !m.shingles.isEmpty else { return false }
        var shared = [Int: Int]()
        for shingle in m.shingles {
            for i in shingleIndex[shingle] ?? [] { shared[i, default: 0] += 1 }
        }
        return shared.contains { index, count in
            count >= 8 && Double(count) / Double(m.shingles.count + passages[index].count - count) >= 0.74
        }
    }
    mutating func add(_ m: StudyMaterial) {
        let sameBody = seen.contains("body/" + m.body)
        seen.formUnion(m.aliases)
        if !sameBody && !m.shingles.isEmpty {
            let index = passages.count
            passages.append(m.shingles)
            for shingle in m.shingles { shingleIndex[shingle, default: []].append(index) }
        }
    }
    mutating func addLegacy(_ key: String) {
        if !key.isEmpty {
            seen.insert("source/" + key)
            let prefix = key.hasPrefix("body/") ? "body/" : (key.hasPrefix("passage.") ? "passage." : "")
            seen.insert("body/" + StudyMaterial.normalized(String(key.dropFirst(prefix.count))))
        }
    }

}
