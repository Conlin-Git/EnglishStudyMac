import Foundation

struct PlannedExercise: Identifiable {
    let root: StudyQuestion
    let question: StudyQuestion
    let fresh: Bool
    var needsPaperComparison = false
    func canSubmit(confirmedPaperQuestion: UUID?) -> Bool {
        !needsPaperComparison || confirmedPaperQuestion == id
    }
    var id: UUID { question.id }
}

struct RecallStatus {
    let due: Date
    let mastered: Bool
    let successes: Int
    let lastReset: Date
}

enum StudyPlanner {
    static let calendar = Calendar.current
    static let dailyLimit = 5
    static let intervals = [1, 3, 7, 14]

    static func material(of q: StudyQuestion) -> String {
        let descriptor = StudyMaterial(q)
        if !descriptor.body.isEmpty { return "body/" + descriptor.body }
        return q.materialID.isEmpty ? q.id.uuidString : q.materialID
    }

    static func isWriting(_ q: StudyQuestion) -> Bool {
        ["写作", "作文", "续写", "应用文"].contains { q.kind.contains($0) }
    }

    static func isListening(_ q: StudyQuestion) -> Bool { q.kind.contains("听力") }
    static func nextDay(_ date: Date, _ days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: date))!
    }

    private struct Presentation: Hashable {
        let source: UUID
        let question: UUID
    }

    private struct Encounter {
        let date: Date
        let order: Int
        let id: UUID
        let question: StudyQuestion?
        var presentation: Presentation? = nil
        var attempt: Attempt? = nil
    }

    /// Reconstruct what was visible when a response was made. The first paper or screen
    /// presentation may grant credit only to a submission from that same presentation.
    static func exposureHistory(_ data: StudyData, through cutoff: Date = .distantFuture,
                                excludingView: UUID? = nil) -> (MaterialHistory, Set<UUID>) {
        let dates = Dictionary(uniqueKeysWithValues: data.exams.map { ($0.id, $0.date) })
        let questions = Dictionary(uniqueKeysWithValues: data.questions.map { ($0.id, $0) })
        // 1.5 had display tokens without timestamps. Keep already recorded legacy results
        // in chronological order, then treat all such materials as seen for future work.
        let legacyEnd = data.attempts.lazy.filter { $0.practiceViewID == nil }.map(\.date).max() ?? .distantPast
        var events: [Encounter] = []
        for q in data.questions {
            if q.parentID == nil, !q.studentAnswer.isEmpty || q.manualWrong != nil {
                events.append(.init(date: q.examID.flatMap { dates[$0] } ?? q.correctedAt,
                                    order: 0, id: q.id, question: q))
            }
            if let token = q.firstPracticeView, token != excludingView {
                events.append(.init(date: q.firstPracticeViewedAt ?? legacyEnd,
                                    order: q.firstPracticeViewedAt == nil ? 4 : 2, id: token, question: q,
                                    presentation: .init(source: token, question: q.id)))
            }
        }
        for sheet in data.paperSheets {
            for entry in sheet.entries {
                let q = questions[entry.questionID]
                let claim = q.flatMap { sheet.printedTranscript(of: $0) ? nil : Presentation(source: sheet.id, question: entry.questionID) }
                events.append(.init(date: sheet.created, order: 1, id: entry.questionID, question: q, presentation: claim))
            }
        }
        let withheld = Set(data.excludedExposureAttempts.map(\.id))
        for a in data.attempts + data.excludedExposureAttempts {
            events.append(.init(date: a.date, order: 3, id: a.id, question: questions[a.questionID], attempt: a))
        }
        events.sort { a, b in
            if a.date != b.date { return a.date < b.date }
            if a.order != b.order { return a.order < b.order }
            return a.id.uuidString < b.id.uuidString
        }
        var history = MaterialHistory()
        var repeated = MaterialHistory()
        var firstPresentations = Set<Presentation>()
        var first = Set<UUID>()
        for event in events where event.date <= cutoff {
            guard let question = event.question else {
                if let a = event.attempt { history.addLegacy(a.materialID) }
                continue
            }
            let material = StudyMaterial(question)
            let seen = history.contains(material)
            if let a = event.attempt {
                let source = a.paperSheetID ?? a.practiceViewID
                let claim = source.map { Presentation(source: $0, question: question.id) }
                let firstView = claim.map { firstPresentations.contains($0) } == true
                if a.isTransfer, !withheld.contains(a.id), !seen || (firstView && !repeated.contains(material)),
                   QuestionQuality.assessableVersion(a, question: question, data: data) {
                    first.insert(a.id)
                }
            } else if !seen, let presentation = event.presentation {
                firstPresentations.insert(presentation)
            }
            if seen { repeated.add(material) }
            history.add(material)
        }
        return (history, first)
    }
    static func firstTransfers(_ data: StudyData) -> Set<UUID> { exposureHistory(data).1 }
    static func fresh(_ q: StudyQuestion, in data: StudyData, now: Date = Date()) -> Bool {
        !exposureHistory(data, through: now).0.contains(StudyMaterial(q))
    }

    static func status(for root: StudyQuestion, in data: StudyData, now: Date = Date()) -> RecallStatus {
        status(for: root, in: data, first: exposureHistory(data, through: now).1, now: now)
    }

    static func status(for root: StudyQuestion, in data: StudyData, first: Set<UUID>, now: Date = Date())
        -> RecallStatus
    {
        var baseline = calendar.startOfDay(for: root.correctedAt)
        let attempts = data.attempts.filter {
            $0.parentID == root.id && $0.date >= root.correctedAt && $0.date <= now
                && QuestionQuality.countsAsLearningEvidence($0, data: data)
        }.sorted {
            $0.date < $1.date
        }
        var qualifying: [(Date, String)] = []
        var lastAdvanced: Date?
        var step = 0
        var due = baseline
        for a in attempts {
            let day = calendar.startOfDay(for: a.date)
            if !a.correct || a.hinted || a.guessed {
                qualifying = []
                baseline = day
                step = 0
                due = nextDay(day, 1)
                lastAdvanced = day
                continue
            }
            if first.contains(a.id) && !qualifying.contains(where: { $0.0 == day || $0.1 == a.materialID }) {
                qualifying.append((day, a.materialID))
            }
            if lastAdvanced != day && day >= due {
                let gap = step == 0 ? 1 : intervals[step] - intervals[step - 1]
                due = nextDay(day, gap)
                lastAdvanced = day
                step = min(step + 1, intervals.count - 1)
            }
        }
        let mastered = qualifying.count >= 2 && qualifying.contains { $0.0 >= nextDay(baseline, 7) }
        return .init(due: due, mastered: mastered, successes: qualifying.count, lastReset: baseline)
    }

    static func canUse(_ q: StudyQuestion, data: StudyData) -> Bool {
        guard QuestionQuality.eligible(q, data: data) else { return false }
        if isListening(q) {
            guard let file = q.audioFile, !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return !data.unavailableAudioFiles.contains(file)
        }
        return true
    }

    static func makePlan(_ data: StudyData, now: Date = Date(), limit: Int = dailyLimit, focusID: UUID? = nil)
        -> [PlannedExercise]
    {
        let today = calendar.startOfDay(for: now)
        let todays = data.attempts.filter { calendar.isDate($0.date, inSameDayAs: today) }
        let capacity = focusID == nil ? max(0, limit - todays.count) : limit
        guard capacity > 0 else { return [] }
        let (seen, first) = exposureHistory(data, through: now)
        let anchor = focusID.flatMap { id in data.questions.first { $0.id == id && $0.isMistake } }
        if focusID != nil && anchor == nil { return [] }
        let roots = data.questions.filter { q in
            guard q.isMistake else { return false }
            guard let anchor else { return true }
            return q.id == anchor.id
                || (WeaknessAnalysis.skill(of: anchor) != nil
                    && WeaknessAnalysis.skill(of: q) == WeaknessAnalysis.skill(of: anchor))
        }
        let status = Dictionary(
            uniqueKeysWithValues: roots.map { ($0.id, self.status(for: $0, in: data, first: first, now: now)) })
        let ranking = Dictionary(
            uniqueKeysWithValues: WeaknessAnalysis.profile(data, firstTransfers: first).enumerated().map {
                ($0.element.id, $0.offset)
            })
        let ordered = roots.filter { root in
            if focusID != nil { return true }
            guard let s = status[root.id], !s.mastered else { return false }
            return s.due <= today
        }.sorted { a, b in
            if a.id == focusID && b.id != focusID { return true }
            if b.id == focusID && a.id != focusID { return false }
            let priorityA = ranking[WeaknessAnalysis.skill(of: a) ?? "待细分 · " + a.kind] ?? Int.max
            let priorityB = ranking[WeaknessAnalysis.skill(of: b) ?? "待细分 · " + b.kind] ?? Int.max
            if priorityA != priorityB { return priorityA < priorityB }
            if status[a.id]!.due != status[b.id]!.due { return status[a.id]!.due < status[b.id]!.due }
            if a.correctedAt != b.correctedAt { return a.correctedAt < b.correctedAt }
            return a.id.uuidString < b.id.uuidString
        }
        let done = Set(todays.map(\.questionID))
        var picked = Set<UUID>()
        var usedNewMaterials = MaterialHistory()
        var result: [PlannedExercise] = []
        // First allocate one slot per due mistake; remaining slots go to a second item.
        for pass in 0..<(focusID == nil ? 2 : max(1, capacity)) {
            for root in ordered {
                guard result.count < capacity else { break }
                let variants = variants(for: root, in: data)
                var distinct = MaterialHistory()
                var unseen = variants.filter { candidate in
                    let m = StudyMaterial(candidate)
                    guard !seen.contains(m), !usedNewMaterials.contains(m), !distinct.contains(m) else { return false }
                    distinct.add(m)
                    return true
                }
                // Hold a final unfamiliar passage for the delayed check when the offline pool is small.
                let beforeDelayedCheck = today < nextDay(status[root.id]?.lastReset ?? root.correctedAt, 7)
                if focusID == nil && beforeDelayedCheck && unseen.count == 1 && (status[root.id]?.successes ?? 0) > 0 {
                    unseen = []
                }
                if focusID == nil && result.contains(where: { $0.root.id == root.id && $0.fresh }) { unseen = [] }
                let eligibleRoot = canUse(root, data: data) ? [root] : []
                let hasReviewedRoot = data.attempts.contains { $0.questionID == root.id && $0.date >= root.correctedAt }
                let pool =
                    focusID != nil
                    ? unseen + eligibleRoot + variants.filter { seen.contains(StudyMaterial($0)) }
                    : (pass == 0 && !hasReviewedRoot ? eligibleRoot + unseen : unseen + eligibleRoot)
                guard let q = pool.first(where: { !done.contains($0.id) && !picked.contains($0.id) }) else { continue }
                let fresh = q.id != root.id && !seen.contains(StudyMaterial(q))
                if fresh { usedNewMaterials.add(StudyMaterial(q)) }
                picked.insert(q.id)
                result.append(.init(root: root, question: q, fresh: fresh))
            }
        }
        return result
    }

    static func extraExercise(for root: StudyQuestion, in data: StudyData, now: Date = Date()) -> PlannedExercise? {
        guard root.isMistake else { return nil }
        let todays = Set(data.attempts.filter { calendar.isDate($0.date, inSameDayAs: now) }.map(\.questionID))
        let seen = exposureHistory(data, through: now).0
        let variants = variants(for: root, in: data)
        let unseen = variants.filter { !seen.contains(StudyMaterial($0)) }
        let pool = unseen + (canUse(root, data: data) ? [root] : []) + variants
        guard let q = pool.first(where: { !todays.contains($0.id) }) else { return nil }
        return .init(root: root, question: q, fresh: q.id != root.id && !seen.contains(StudyMaterial(q)))
    }

    static func aligned(_ question: StudyQuestion, with root: StudyQuestion) -> Bool {
        guard isListening(root) == isListening(question), isWriting(root) == isWriting(question) else { return false }
        if question.id == root.id { return true }
        if let canonical = OfflineExercise.all.first(where: { "offline." + $0.key == question.materialID }),
           canonical.matches(root), canonical.skill == question.skill {
            return true
        }
        guard let skill = WeaknessAnalysis.skill(of: root) else { return false }
        return WeaknessAnalysis.skill(of: question) == skill
    }

    static func variants(for root: StudyQuestion, in data: StudyData) -> [StudyQuestion] {
        let curated = data.questions.filter {
            $0.parentID == nil && $0.id != root.id && $0.origin == "真题" && $0.studentAnswer.isEmpty
                && WeaknessAnalysis.skill(of: root) != nil
                && WeaknessAnalysis.skill(of: $0) == WeaknessAnalysis.skill(of: root)
        }
        let linked = data.questions.filter { $0.parentID == root.id }
        let existing = Set(data.questions.map(\.id))
        let bundled = OfflineExercise.all.filter { $0.matches(root) }.map { $0.question(for: root) }.filter {
            !existing.contains($0.id)
        }
        return (curated + linked + bundled).filter { aligned($0, with: root) && canUse($0, data: data) }
    }

    static func available(_ item: PlannedExercise, in data: StudyData) -> Bool {
        guard let root = data.questions.first(where: { $0.id == item.root.id }), root.isMistake,
            root.skill == item.root.skill
        else { return false }
        let q = data.questions.first(where: { $0.id == item.id }) ?? item.question
        guard aligned(q, with: root), q.kind == item.question.kind, q.audioFile == item.question.audioFile,
            q.skill == item.question.skill, q.passage == item.question.passage, q.prompt == item.question.prompt, q.options == item.question.options,
            q.answer == item.question.answer
        else { return false }
        return canUse(q, data: data)
    }

    /// Store the item with its response in one transaction, including offline items generated lazily.
    @discardableResult
    static func record(
        _ item: PlannedExercise, response: String, hinted: Bool, guessed: Bool,
        manualCorrect: Bool?, onPaper: Bool, into data: inout StudyData, now: Date = Date(),
        confirmedPaperQuestion: UUID? = nil, presentationID: UUID? = nil, sheetID: UUID? = nil
    ) -> Attempt? {
        guard let response = prepareAttempt(
            item, response: response, hinted: hinted, guessed: guessed, manualCorrect: manualCorrect,
            onPaper: onPaper, in: data, now: now, confirmedPaperQuestion: confirmedPaperQuestion,
            presentationID: presentationID, sheetID: sheetID,
            alreadyAnswered: { questionID, parentID in
                data.attempts.contains {
                    $0.questionID == questionID && $0.parentID == parentID
                        && calendar.isDate($0.date, inSameDayAs: now)
                }
            }
        ) else { return nil }
        if let question = response.newQuestion { data.questions.append(question) }
        data.attempts.append(response.attempt)
        return response.attempt
    }

    static func prepareAttempt(
        _ item: PlannedExercise, response: String, hinted: Bool, guessed: Bool, manualCorrect: Bool?,
        onPaper: Bool, in data: StudyData, now: Date, confirmedPaperQuestion: UUID? = nil,
        presentationID: UUID?, sheetID: UUID? = nil, alreadyAnswered: (UUID, UUID) -> Bool
    ) -> (attempt: Attempt, newQuestion: StudyQuestion?)? {
        guard item.canSubmit(confirmedPaperQuestion:confirmedPaperQuestion),
            available(item, in: data), let root = data.questions.first(where: { $0.id == item.root.id }) else {
            return nil
        }
        if let sheetID {
            guard onPaper, let sheet = data.paperSheets.first(where: { $0.id == sheetID }),
                  let printable = sheet.remaining(in: data, now: now).first(where: { $0.root.id == root.id && $0.id == item.id }),
                  printable.canSubmit(confirmedPaperQuestion: confirmedPaperQuestion)
            else { return nil }
        }
        let stored = data.questions.first { $0.id == item.id }
        var q = stored ?? item.question
        guard canUse(q, data: data), !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        guard !alreadyAnswered(q.id, root.id), !isWriting(q) || manualCorrect != nil else { return nil }
        if stored == nil { q.correctedAt = now }
        var a = Attempt(questionID: q.id, parentID: root.id)
        a.date = now
        a.practiceViewID = presentationID
        a.paperSheetID = sheetID
        a.response = response
        if let index = q.options.indices.first(where: { optionLabel($0) == response.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }) {
            a.submittedChoiceText = q.options[index]
        }
        a.correct = isWriting(q) ? (manualCorrect == true) : q.accepts(response)
        a.hinted = hinted
        a.guessed = guessed
        a.materialID = material(of: q)
        a.isTransfer = q.id != root.id
        a.mode = onPaper ? "纸上" : "客户端"
        return (a, stored == nil ? q : nil)
    }
}
