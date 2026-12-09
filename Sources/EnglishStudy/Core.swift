import Foundation

struct Exam: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var date = Date()
    var variant = ""
    var isDemo = false
    var expectedNumbers: [String]?
    var checkedMaterialPageIDs: [UUID]?
    var coverageDecisions: [String:String]?
    var score: ExamScore?
}
struct PageAsset: Codable, Identifiable, Equatable {
    var id = UUID()
    var examID: UUID
    var role = "试卷" // 试卷、答题卡、参考答案、听力
    var file = "" // relative content-addressed path from store.importFile
    var name = ""
    var index = 0 // zero-based source PDF page
    var order = 0
    var text = ""
    var state = "待识别"
}
struct StudyQuestion: Codable, Identifiable, Equatable {
    var id = UUID()
    var examID: UUID?
    var number = ""
    var kind = "阅读理解"
    var passage = ""
    var prompt = ""
    var options: [String] = [] // plain option texts in A, B ... order
    var studentAnswer = ""
    var answer = ""
    var explanation = ""
    var skill = ""
    var cause = ""
    var causeConfirmed: Bool?
    var confirmed = false
    var pageIDs: [UUID] = []
    var origin = "试卷" // 试卷、原创、真题
    var parentID: UUID? // source mistake for authored variants
    var sourceID: UUID?
    var materialID = "" // shared across questions from same passage; fallback to normalized passage or question ID
    var manualWrong: Bool? // human grading override, especially writing; nil -> compare
    var authorReview: String?
    var authorRequest: String?
    var blindAnswer: String?
    var quality: QuestionQualityRecord?
    var revisions: [String] = []
    var correctedAt = Date()
    var audioFile: String?
    var firstPracticeViewedAt: Date?
    var firstPracticeView: UUID? // Identifies the first on-screen presentation, including abandoned exercises.
}
struct Attempt: Codable, Identifiable, Equatable {
    var id = UUID()
    var questionID: UUID
    var parentID: UUID // reviewed mistake
    var date = Date()
    var response = ""
    var correct = false
    var hinted = false
    var guessed = false
    var materialID = ""
    var isTransfer = false
    var mode = "客户端"
    var submittedChoiceText: String? // Actual option selected before later editorial changes.
    var practiceViewID: UUID? // The presentation during which the student submitted.
    var paperSheetID: UUID?
    var reflection: PracticeReflection?
}
struct ExamSource: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var year = ""
    var url = ""
    var notes = ""
    var file: String?
    var skills: [String] = []
}
struct StudyData: Codable, Equatable {
    var exams: [Exam] = []
    var pages: [PageAsset] = []
    var questions: [StudyQuestion] = []
    var attempts: [Attempt] = []
    var sources: [ExamSource] = []
    var paperSheets: [PracticeSheet] = []
    // Derived only in the learning projection. Withheld responses still represent material seen.
    var excludedExposureAttempts: [Attempt] = []
    var unavailableAudioFiles = Set<String>()
    enum CodingKeys: String, CodingKey { case exams, pages, questions, attempts, sources, paperSheets }
}

extension StudyData {
    /// Present the corrected reading of older machine-scored free answers without rewriting
    /// the original attempt, a teacher's writing grade, or an answer to a revised question.
    mutating func refreshOpenAnswerEvidence() {
        let byID = Dictionary(uniqueKeysWithValues:questions.map { ($0.id,$0) })
        for i in attempts.indices {
            let resolved = attempts[i].resolvingOpenAnswer(with: byID[attempts[i].questionID])
            if attempts[i].correct != resolved.correct { attempts[i] = resolved }
        }
    }
}

extension Attempt {
    func resolvingOpenAnswer(with question: StudyQuestion?) -> Attempt {
        guard let q = question, q.options.isEmpty, !StudyPlanner.isWriting(q),
              q.correctedAt <= date, !response.isEmpty, !q.answer.isEmpty else { return self }
        var resolved = self
        resolved.correct = q.accepts(response)
        return resolved
    }
}

extension StudyQuestion {
    /// A listening transcript belongs in the explanation, not on the unanswered paper.
    var passageBeforeSubmission: String { StudyPlanner.isListening(self) ? "" : passage }

    func accepts(_ response: String) -> Bool {
        matchesStudyAnswer(response, answer, choice: !options.isEmpty)
    }

    /// Applies to the student's original exam response. Missing work stays ungraded.
    var isMistake: Bool {
        guard origin == "试卷" || origin == "真题", parentID == nil, confirmed,
              !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let manualWrong { return manualWrong }
        guard !StudyPlanner.isWriting(self) else { return false }
        guard !studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !accepts(studentAnswer)
    }
}

/// A vertical bar separates explicitly accepted alternatives.
func matchesStudyAnswer(_ response: String, _ key: String, choice: Bool? = nil) -> Bool {
    func normalized(_ source: String) -> String {
        source.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    let value = normalized(response)
    let accepted = key.precomposedStringWithCompatibilityMapping.components(separatedBy: "|").map(normalized)
    let letters = choice ?? accepted.allSatisfy { $0.count == 1 && "ABCDEFG".contains($0.uppercased()) }
    return !value.isEmpty && accepted.contains { letters ? $0.uppercased() == value.uppercased() : $0 == value }
}

struct PracticeSheet: Codable, Identifiable, Equatable {
    var id = UUID()
    var created = Date()
    var entries: [PaperEntry] = []
    var omitsListeningTranscript: Bool?
    // Older libraries omit this field. Those sheets were only saved after printing.
    var pendingPrint: Bool?
}
struct PaperEntry: Codable, Equatable {
    var parentID: UUID
    var questionID: UUID
    var issuedSignature: String?
}
