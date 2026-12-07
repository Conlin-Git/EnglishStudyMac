import XCTest
@testable import EnglishStudy

final class ExposureJourneyQA: XCTestCase {
    let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-86400 * 20)

    private func root() -> StudyQuestion {
        StudyQuestion(passage: "One visitor came before noon.", prompt: "What is known?",
                      options: ["One visitor arrived.", "Nobody visited."], studentAnswer: "B",
                      answer: "A", skill: "范围限定", confirmed: true, correctedAt: start)
    }

    private func variants(_ root: StudyQuestion, _ data: StudyData) -> [PlannedExercise] {
        StudyPlanner.variants(for: root, in: data).map { PlannedExercise(root: root, question: $0, fresh: true) }
    }

    func testAbandonedViewAcrossRootsCannotSupplyAFirstTransferOrMastery() throws {
        let q = root(), sibling = root()
        var data = StudyData(questions: [q, sibling])
        let bank = variants(q, data), alias = variants(sibling, data)[0]
        let shown = start.addingTimeInterval(300)
        XCTAssertTrue(UncuedCheck.open(alias, viewID: UUID(), uncued: false, in: &data, now: shown))
        XCTAssertFalse(StudyPlanner.fresh(bank[0].question, in: data, now: shown))
        let later = StudyPlanner.nextDay(start, 2)
        let familiar = try XCTUnwrap(StudyPlanner.record(bank[0], response: bank[0].question.answer, hinted: false, guessed: false, manualCorrect: nil, onPaper: false, into: &data, now: later))
        XCTAssertFalse(StudyPlanner.firstTransfers(data).contains(familiar.id))
        XCTAssertTrue(StudyPlanner.fresh(bank[1].question, in: data, now: later))
        let last = StudyPlanner.nextDay(start, 8)
        _ = try XCTUnwrap(StudyPlanner.record(bank[1], response: bank[1].question.answer, hinted: false, guessed: false, manualCorrect: nil, onPaper: false, into: &data, now: last))
        XCTAssertEqual(StudyPlanner.status(for: q, in: data, now: last).successes, 1)
        XCTAssertFalse(StudyPlanner.status(for: q, in: data, now: last).mastered)
    }

    func testFirstPaperReturnAndLaterClientAttemptHaveDifferentEvidence() throws {
        let q = root()
        var data = StudyData(questions: [q])
        let items = variants(q, data)
        let a = items[0], b = items[1]
        data.questions += [a.question, b.question]
        let sheet = PracticeSheet(created: start, entries: [a,b].map {
            PaperEntry(parentID: q.id, questionID: $0.id, issuedSignature: PaperEntry.signature(of: $0.question, root: q))
        })
        data.paperSheets.append(sheet)
        let now = StudyPlanner.nextDay(start, 1)
        XCTAssertFalse(StudyPlanner.fresh(a.question, in: data, now: now))
        let client = try XCTUnwrap(StudyPlanner.record(a, response: a.question.answer, hinted: false, guessed: false,
                                                       manualCorrect: nil, onPaper: false, into: &data, now: now))
        let paper = try XCTUnwrap(StudyPlanner.record(b, response: b.question.answer, hinted: false, guessed: false,
                                                      manualCorrect: nil, onPaper: true, into: &data, now: now))
        data.attempts[data.attempts.count - 1].paperSheetID = sheet.id
        XCTAssertFalse(StudyPlanner.firstTransfers(data).contains(client.id))
        XCTAssertTrue(StudyPlanner.firstTransfers(data).contains(paper.id))
    }

    func testStalePaperSheetCannotBeReenteredOnANewDay() throws {
        let q = root()
        var data = StudyData(questions: [q])
        let item = variants(q, data)[0]
        data.questions.append(item.question)
        let sheet = PracticeSheet(created: start, entries: [PaperEntry(parentID: q.id, questionID: item.id,
                                                  issuedSignature: PaperEntry.signature(of: item.question, root: q))])
        data.paperSheets.append(sheet)
        let first = StudyPlanner.nextDay(start, 1), second = StudyPlanner.nextDay(start, 2)
        _ = try XCTUnwrap(StudyPlanner.record(item, response: item.question.answer, hinted: false, guessed: false,
                                             manualCorrect: nil, onPaper: true, into: &data, now: first, sheetID: sheet.id))
        XCTAssertNil(StudyPlanner.record(item, response: item.question.answer, hinted: false, guessed: false,
                                       manualCorrect: nil, onPaper: true, into: &data, now: second, sheetID: sheet.id))
    }

    func testOldPrintedListeningTranscriptCannotCountAsIndependentListening() throws {
        var q = root()
        q.kind = "听力"
        q.audioFile = "test.m4a"
        var data = StudyData(questions: [q])
        let sheet = PracticeSheet(created: start, entries: [PaperEntry(parentID: q.id, questionID: q.id,
                                                     issuedSignature: PaperEntry.signature(of: q, root: q))])
        data.paperSheets.append(sheet)
        XCTAssertTrue(sheet.remaining(in: data, now: start).isEmpty)
    }

    func testPrintedListeningQuestionWithholdsTheTranscript() throws {
        var q = root()
        q.kind = "听力"
        q.passage = "The secret platform number is seventeen."
        q.audioFile = "audio.m4a"
        let item = PlannedExercise(root: q, question: q, fresh: false)
        let doc = try XCTUnwrap(PracticePrinting.document(items: [item], sheet: PracticeSheet()))
        let paper = try XCTUnwrap(doc.string)
        XCTAssertFalse(paper.contains("secret platform"))
        XCTAssertTrue(paper.contains(q.prompt))
        XCTAssertTrue(paper.contains("音频"))
    }

    func testWithdrawnExposureStillBlocksAliasedEvidenceAndSameViewCanCountOnce() throws {
        let q = root(), sibling = root()
        var data = StudyData(questions: [q, sibling])
        let item = variants(q, data)[0], other = variants(sibling, data)[0]
        let token = UUID()
        XCTAssertTrue(UncuedCheck.open(item, viewID: token, uncued: false, in: &data, now: start))
        let first = try XCTUnwrap(StudyPlanner.record(item, response: item.question.answer, hinted: false, guessed: false,
                                      manualCorrect: nil, onPaper: false, into: &data, now: start, presentationID: token))
        XCTAssertEqual(StudyPlanner.firstTransfers(data), [first.id])
        data.excludedExposureAttempts = data.attempts
        data.attempts = []
        data.questions = [q, sibling, item.question] // Also models old files without display metadata.
        XCTAssertFalse(StudyPlanner.fresh(other.question, in: data))
        let retry = try XCTUnwrap(StudyPlanner.record(other, response: other.question.answer, hinted: false, guessed: false,
                                           manualCorrect: nil, onPaper: false, into: &data, now: StudyPlanner.nextDay(start, 3)))
        XCTAssertFalse(StudyPlanner.firstTransfers(data).contains(retry.id))
        XCTAssertFalse(StudyPlanner.firstTransfers(data).contains(first.id))
    }

    func testLegacyBlindSubmissionRetainsItsValidHistoricalResult() throws {
        let q = root()
        var data = StudyData(questions: [q])
        let old = variants(q, data)[0]
        var v = old.question
        v.firstPracticeView = UUID()
        var answer = Attempt(questionID: old.id, parentID: q.id)
        answer.date = StudyPlanner.nextDay(start, 1)
        answer.isTransfer = true
        answer.correct = true
        answer.mode = UncuedCheck.mode
        data.questions.append(v)
        data.attempts = [answer]
        XCTAssertEqual(UncuedCheck.observations(in: data, since: .distantPast).map(\.id), [answer.id])
        XCTAssertFalse(StudyPlanner.fresh(v, in: data))
    }

    func testEditingAnAbandonedQuestionPreservesTheOldMaterialAsSeen() throws {
        let q = root()
        var data = StudyData(questions: [q])
        let item = variants(q, data)[0]
        var stale = item.question
        XCTAssertTrue(UncuedCheck.open(item, viewID: UUID(), uncued: false, in: &data, now: start))
        stale.passage = "A replacement about seven neighbours working in a shared kitchen."
        stale.prompt = "Which claim is true of this kitchen?"
        AuthoredQuestionChanges.save(stale, in: &data)
        let archived = try XCTUnwrap(data.questions.first { $0.id == item.id })
        XCTAssertEqual(archived.passage, item.question.passage)
        XCTAssertFalse(StudyPlanner.fresh(item.question, in: data))
        XCTAssertNotNil(data.questions.first { $0.passage == stale.passage && $0.id != item.id })
    }

    @MainActor func testMissingLocalAudioRoutesHomeToRepairWithoutLosingTheReference() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try StudyStore(root: folder)
        var q = root()
        q.kind = "听力"
        q.audioFile = "missing.m4a"
        try store.commit(StudyData(questions: [q]))
        XCTAssertEqual(store.data.questions.first?.audioFile, "missing.m4a")
        XCTAssertTrue(StudyPlanner.makePlan(store.learningData).isEmpty)
        guard case .needsMaterial = StudentStart.assess(store.learningData, coverage: store.coverageCounts) else {
            return XCTFail("首页应直接提示补音频")
        }
    }

    func testPaperAudioUsesPrintedOrdinalEvenIfPreviousQuestionHasNoReturn() {
        let reading = root()
        var listening = root()
        listening.kind = "听力"
        listening.audioFile = "local.wav"
        let exercises = [reading, listening].map { PlannedExercise(root: $0, question: $0, fresh: false) }
        let sheet = PracticeSheet(entries: exercises.map { PaperEntry(parentID: $0.root.id, questionID: $0.id) },
                                  omitsListeningTranscript: true)
        let data = StudyData(questions: [reading, listening], paperSheets: [sheet])
        let tracks = sheet.audioTracks(for: sheet.remaining(in: data))
        XCTAssertEqual(tracks.map(\.number), [2])
        XCTAssertEqual(tracks.map(\.file), ["local.wav"])
        XCTAssertTrue(data.attempts.isEmpty)
    }

    func testBlankAudioReferenceCannotProduceSilentListeningPractice() {
        var q = root()
        q.kind = "听力"
        q.audioFile = "  "
        let data = StudyData(questions: [q])
        XCTAssertFalse(StudyPlanner.canUse(q, data: data))
        XCTAssertTrue(StudyPlanner.makePlan(data).isEmpty)
    }
}
