import Foundation

/// An optional low-stakes check using distinct, independently gradable text materials.
enum UncuedCheck {
    static let mode = "陌生材料小测"

    static func plan(in evidence: StudyData, history data: StudyData, now: Date = Date()) -> [PlannedExercise] {
        let capacity = min(2, StudyPlanner.dailyLimit - data.attempts.filter {
            Calendar.current.isDate($0.date, inSameDayAs: now)
        }.count)
        guard capacity > 0 else { return [] }

        var seen = history(in: data)
        let reserved = delayedMaterials(in: evidence, seen: seen, now: now)
        var skills = Set<String>()
        var result: [PlannedExercise] = []
        for root in evidence.questions where root.isMistake {
            guard let skill = WeaknessAnalysis.skill(of: root), !skills.contains(skill),
                  !StudyPlanner.isWriting(root), !StudyPlanner.isListening(root) else { continue }
            let variants = unseenVariants(StudyPlanner.variants(for: root, in: evidence), seen: seen)
            guard let question = variants.first(where: { candidate in
                guard let tested = WeaknessAnalysis.skill(of: candidate) else { return false }
                return !skills.contains(tested) && !reserved.contains(StudyMaterial(candidate))
            }), let tested = WeaknessAnalysis.skill(of: question) else { continue }
            seen.add(StudyMaterial(question))
            skills.formUnion([skill, tested])
            result.append(.init(root: root, question: question, fresh: true))
            if result.count == capacity { break }
        }
        return result
    }

    private static func unseenVariants(_ reviewed: [StudyQuestion], seen: MaterialHistory) -> [StudyQuestion] {
        var picked = seen
        return reviewed.filter { q in
            let m = StudyMaterial(q)
            guard !StudyPlanner.isListening(q), !StudyPlanner.isWriting(q),
                  uncuedText(q), !picked.contains(m) else { return false }
            picked.add(m)
            return true
        }
    }

    /// Two original mistakes may share the same collection of offline passages.
    /// Reserve the material itself across all possible entry points into the check.
    private static func delayedMaterials(in data: StudyData, seen: MaterialHistory, now: Date) -> MaterialHistory {
        let cutoff = StudyPlanner.nextDay(now, -6)
        let recentAttempts = Set(data.attempts.filter { $0.date >= cutoff && $0.date <= now }.map(\.parentID))
        var reserved = MaterialHistory()
        for root in data.questions where root.isMistake
            && (root.correctedAt >= cutoff || recentAttempts.contains(root.id)) {
            let reviewed = StudyPlanner.variants(for: root, in: data)
            let unseen = unseenVariants(reviewed, seen: seen)
            guard unseen.count == 1, let last = unseen.first,
                  recentAttempts.contains(root.id) || reviewed.contains(where: { seen.contains(StudyMaterial($0)) })
            else { continue }
            let status = StudyPlanner.status(for: root, in: data, now: now)
            if Calendar.current.startOfDay(for: now) < StudyPlanner.nextDay(status.lastReset, 7) {
                reserved.add(StudyMaterial(last))
            }
        }
        return reserved
    }

    // Published exercises can contain a teacher's skill label in the student-facing text.
    // Such material remains useful for coached practice.
    static func uncuedText(_ question: StudyQuestion) -> Bool {
        let face = ([question.passage, question.prompt] + question.options).joined(separator: "\n")
        guard !question.skill.isEmpty, !face.localizedCaseInsensitiveContains(question.skill) else { return false }
        let coaching = [
            #"(?i)(?:考点|解题提示|考查点|参考答案|answer key|skill tested|hint)\s*[:：]"#,
            #"(?i)\buse the (?:simple present|simple past|past perfect|present perfect)\b"#,
            #"(?i)\bwhich verb form best expresses the order of the two past events\b"#
        ]
        return !coaching.contains { face.range(of: $0, options: .regularExpression) != nil }
    }

    // Use the unfiltered library for exposure. A disputed question can still have been seen.
    private static func history(in data: StudyData, allowing currentView: UUID? = nil) -> MaterialHistory {
        var seen = StudyPlanner.exposureHistory(data, excludingView: currentView).0
        let printed = Set(data.paperSheets.flatMap { $0.entries.map(\.questionID) })
        for q in data.questions where printed.contains(q.id)
            || (q.firstPracticeView != nil && q.firstPracticeView != currentView)
            || !q.studentAnswer.isEmpty || q.manualWrong != nil {
            seen.add(StudyMaterial(q))
        }
        return seen
    }

    /// Persist before showing a question. Closing a window or skipping does not undo exposure.
    static func open(_ item: PlannedExercise, viewID: UUID, uncued: Bool, in data: inout StudyData,
                     now: Date = Date()) -> Bool {
        guard StudyPlanner.available(item, in: data) else { return false }
        if uncued {
            let seen = history(in: data)
            let material = StudyMaterial(item.question)
            guard item.id != item.root.id, !StudyPlanner.isListening(item.question), !StudyPlanner.isWriting(item.question),
                  uncuedText(item.question), !seen.contains(material),
                  !delayedMaterials(in: data, seen: seen, now: now).contains(material),
                  data.attempts.filter({ Calendar.current.isDate($0.date, inSameDayAs: now) }).count < StudyPlanner.dailyLimit
            else { return false }
        }
        guard item.id != item.root.id else { return true }
        if let i = data.questions.firstIndex(where: { $0.id == item.id }) {
            if data.questions[i].firstPracticeView == nil {
                data.questions[i].firstPracticeView = viewID
                data.questions[i].firstPracticeViewedAt = now
            }
        } else {
            var q = item.question
            q.firstPracticeView = viewID
            q.firstPracticeViewedAt = now
            data.questions.append(q)
        }
        return true
    }

    static func submit(_ item: PlannedExercise, viewID: UUID, response: String, guessed: Bool,
                       in data: inout StudyData, now: Date = Date()) -> Attempt? {
        guard data.questions.contains(where: { $0.id == item.id && $0.firstPracticeView == viewID }),
              !history(in: data, allowing: viewID).contains(StudyMaterial(item.question)),
              data.attempts.filter({ Calendar.current.isDate($0.date, inSameDayAs: now) }).count < StudyPlanner.dailyLimit,
              let attempt = StudyPlanner.record(item, response: response, hinted: false, guessed: guessed,
                                                manualCorrect: nil, onPaper: false, into: &data, now: now, presentationID: viewID),
              let index = data.attempts.firstIndex(where: { $0.id == attempt.id })
        else { return nil }
        data.attempts[index].mode = mode
        return data.attempts[index]
    }

    static func observations(in data: StudyData, since cutoff: Date) -> [Attempt] {
        let first = StudyPlanner.firstTransfers(data)
        return data.attempts.filter { $0.mode == mode && $0.date >= cutoff && first.contains($0.id)
            && !$0.hinted && QuestionQuality.countsAsLearningEvidence($0, data: data)
        }.sorted { $0.date > $1.date }
    }
}
