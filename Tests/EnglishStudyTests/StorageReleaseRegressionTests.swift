import CSQLite
import PDFKit
import XCTest
@testable import EnglishStudy

final class StorageReleaseRegressionTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func execute(_ sql: String, at root: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open(root.appendingPathComponent("Study.sqlite").path, &database) == SQLITE_OK,
              sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw StudyError.message(database.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite")
        }
    }

    private func exercise() -> PlannedExercise {
        var q = StudyQuestion()
        q.kind = "语法填空"
        q.prompt = "They ___ (be) ready."
        q.answer = "are"
        q.studentAnswer = "is"
        q.confirmed = true
        q.correctedAt = .distantPast
        return PlannedExercise(root: q, question: q, fresh: false)
    }

    @MainActor func testPrintDuringConflictRemainsRecoverableWithSameNumber() throws {
        let library = try folder()
        let item = exercise()
        let store = try StudyStore(root: library)
        XCTAssertTrue(store.update { $0.questions.append(item.question) })
        let sheet = PracticeSheet(entries: [PaperEntry(
            parentID: item.id, questionID: item.id,
            issuedSignature: PaperEntry.signature(of: item.question, root: item.root))])
        let pdf = try XCTUnwrap(PracticePrinting.document(items: [item], sheet: sheet))
        XCTAssertTrue(try XCTUnwrap(pdf.string).contains(sheet.id.uuidString.prefix(6)))

        var reachedPrinter = false
        XCTAssertThrowsError(try store.printPaperSheet(sheet, items: [item]) {
            reachedPrinter = true
            do {
                let concurrent = try StudyStore(root: library)
                XCTAssertEqual(concurrent.data.paperSheets.first?.id, sheet.id)
                XCTAssertEqual(concurrent.data.paperSheets.first?.pendingPrint, true)
                XCTAssertTrue(concurrent.update { $0.sources.append(ExamSource(title: "其他窗口")) })
            } catch { XCTFail(error.localizedDescription) }
            return true
        })
        XCTAssertTrue(reachedPrinter)

        let reopened = try StudyStore(root: library)
        let pending = try XCTUnwrap(reopened.data.paperSheets.first)
        XCTAssertEqual(pending.id, sheet.id)
        XCTAssertEqual(pending.pendingPrint, true)
        XCTAssertTrue(pending.remaining(in: reopened.learningData).isEmpty)
        try reopened.confirmPaperPrint(sheet.id)
        let confirmed = try StudyStore(root: library)
        let issued = try XCTUnwrap(confirmed.data.paperSheets.first)
        XCTAssertEqual(issued.id, sheet.id)
        let problem = try XCTUnwrap(issued.remaining(in: confirmed.learningData).first)
        XCTAssertTrue(confirmed.update {
            XCTAssertNotNil(StudyPlanner.record(
                problem, response: "are", hinted: false, guessed: false, manualCorrect: nil,
                onPaper: true, into: &$0, sheetID: sheet.id))
        })
        XCTAssertEqual(try StudyStore(root: library).data.attempts.first?.paperSheetID, sheet.id)
    }

    @MainActor func testCancelledPrintLeavesNoIssuedSheetAndStaleWriterNeverPrints() throws {
        let library = try folder()
        let item = exercise()
        let store = try StudyStore(root: library)
        let stale = try StudyStore(root: library)
        let sheet = PracticeSheet(entries: [.init(parentID: item.id, questionID: item.id)])
        try store.printPaperSheet(sheet, items: [item]) { false }
        XCTAssertTrue(try StudyStore(root: library).data.paperSheets.isEmpty)
        XCTAssertThrowsError(try stale.printPaperSheet(sheet, items: [item]) {
            XCTFail("未能持久化编号时不应调用打印操作")
            return true
        })
    }

    @MainActor func testRollbackAfterInstallationLeavesNewAndSharedAttachmentsConsistent() async throws {
        let directory = try folder()
        let store = try StudyStore(root: directory.appendingPathComponent("library"))
        let source = directory.appendingPathComponent("shared.pdf")
        let contents = Data("shared".utf8)
        try contents.write(to: source)
        let original = try await store.prepareAsset(source)
        XCTAssertTrue(store.update(asset: original) { $0.sources.append(ExamSource(file: original.key)) })

        let stale = try StudyStore(root: store.root)
        let extra = directory.appendingPathComponent("new.pdf")
        try Data("new".utf8).write(to: extra)
        let new = try await store.prepareAsset(extra)
        let shared = try await store.prepareAsset(source)
        XCTAssertTrue(store.update { $0.sources.append(ExamSource(title: "新版本")) })
        XCTAssertFalse(stale.update(asset: new) { $0.sources.append(ExamSource(file: new.key)) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL(new.key).path))

        try execute("""
            CREATE TRIGGER reject_revision BEFORE INSERT ON meta WHEN NEW.key='revision'
            BEGIN SELECT RAISE(ABORT,'test: commit rejected'); END;
            """, at: store.root)
        XCTAssertFalse(store.update(asset: new) { $0.sources.append(ExamSource(file: new.key)) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL(new.key).path))
        XCTAssertFalse(store.update(asset: shared) { $0.sources.append(ExamSource(file: shared.key)) })
        XCTAssertEqual(try Data(contentsOf: store.fileURL(shared.key)), contents)

        let damaged = Data("damaged".utf8)
        try damaged.write(to: store.fileURL(shared.key), options: .atomic)
        let repair = try await store.prepareAsset(source)
        XCTAssertFalse(store.update(asset: repair) { _ in })
        XCTAssertEqual(try Data(contentsOf: store.fileURL(shared.key)), damaged)
        try execute("DROP TRIGGER reject_revision", at: store.root)
        XCTAssertTrue(store.update(asset: repair) { _ in })
        XCTAssertEqual(try Data(contentsOf: store.fileURL(shared.key)), contents)
        XCTAssertEqual(try StudyStore(root: store.root).data.sources.filter { $0.file == shared.key }.count, 1)
    }

    @MainActor func testBackgroundBackupRejectsBrokenAttachmentAndRoundTripsValidArchive() async throws {
        let dir = try folder()
        let store = try StudyStore(root: dir.appendingPathComponent("library"))
        let url = dir.appendingPathComponent("audio.m4a")
        let input = Data(repeating: 42, count: 2_000_000)
        try input.write(to: url)
        let asset = try await store.prepareAsset(url)
        XCTAssertTrue(store.update(asset: asset) { $0.sources.append(ExamSource(file: asset.key)) })
        let destination = dir.appendingPathComponent("archive")
        let attachment = store.fileURL(asset.key)
        try Data("corrupt".utf8).write(to: attachment, options: .atomic)
        do {
            try await store.backupInBackground(to: destination)
            XCTFail("破损附件不应输出备份")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        }
        try input.write(to: attachment, options: .atomic)
        try await store.backupInBackground(to: destination)
        let restored = try StudyStore(root: dir.appendingPathComponent("restored"))
        try restored.restore(from: destination)
        XCTAssertEqual(restored.data.sources, store.data.sources)
        XCTAssertEqual(try Data(contentsOf: restored.fileURL(asset.key)), input)
    }

    @MainActor func testIncrementalAnswerMatchesGeneralUpdateAndRetainsRevisionChecks() throws {
        let library = try folder()
        let item = exercise()
        let store = try StudyStore(root: library)
        let now = Date()
        let older = Attempt(questionID: item.id, parentID: item.id,
                            date: StudyPlanner.nextDay(now, -1), response: "are", correct: false)
        XCTAssertTrue(store.update {
            $0.questions.append(item.question)
            $0.attempts.append(older)
        })
        let stale = try StudyStore(root: library)
        let view = UUID()
        var reference = store.data
        let expected = try XCTUnwrap(StudyPlanner.record(
            item, response: "are", hinted: true, guessed: true, manualCorrect: nil,
            onPaper: false, into: &reference, now: now, presentationID: view))
        let actual = try XCTUnwrap(store.recordScreenAttempt(
            item, response: "are", hinted: true, guessed: true, manualCorrect: nil, presentationID: view, now: now))
        reference.attempts[reference.attempts.count - 1].id = actual.id
        XCTAssertEqual(store.data.attempts, reference.attempts)
        XCTAssertEqual(actual.correct, expected.correct)
        XCTAssertEqual(actual.practiceViewID, view)
        XCTAssertNil(try store.recordScreenAttempt(
            item, response: "are", hinted: false, guessed: false, manualCorrect: nil, presentationID: nil, now: now))
        XCTAssertThrowsError(try stale.recordScreenAttempt(
            item, response: "are", hinted: false, guessed: false, manualCorrect: nil, presentationID: nil, now: now))
        XCTAssertEqual(stale.data.attempts, [older])
        let reopened = try StudyStore(root: library)
        XCTAssertEqual(reopened.data, store.data)
        XCTAssertEqual(reopened.learningData, store.learningData)
        XCTAssertEqual(reopened.learningData.attempts.first?.correct, true)
        XCTAssertEqual(reopened.learningData.attempts.last, actual)
    }

    @MainActor func testOlderDatabaseGainsPositionIndexWithoutReorderingRecords() throws {
        let library = try folder()
        let store = try StudyStore(root: library)
        let item = exercise()
        let ids = (0..<4).map { _ in UUID() }.sorted { $0.uuidString > $1.uuidString }
        let attempts = ids.map { Attempt(id: $0, questionID: item.id, parentID: item.id) }
        XCTAssertTrue(store.update {
            $0.questions = [item.question]
            $0.attempts = attempts
        })
        try execute("DROP INDEX records_collection_position", at: library)
        let reopened = try StudyStore(root: library)
        XCTAssertEqual(reopened.data.attempts, attempts)
        try execute("DROP INDEX records_collection_position", at: library)
    }
}
