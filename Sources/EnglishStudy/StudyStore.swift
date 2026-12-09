import Foundation
import Darwin
import Combine
import CSQLite

enum StudyError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return nil
    }
}

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class StudyDatabase {
    private var connection: OpaquePointer?
    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let info = message
            sqlite3_close(connection)
            throw StudyError.message(info)
        }
        sqlite3_busy_timeout(connection, 4000)
        try execute("CREATE TABLE IF NOT EXISTS records (collection TEXT NOT NULL, id TEXT NOT NULL, position INTEGER NOT NULL, body BLOB NOT NULL, PRIMARY KEY(collection,id))")
        try execute("CREATE INDEX IF NOT EXISTS records_collection_position ON records(collection, position)")
        try execute("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value INTEGER NOT NULL)")
    }
    deinit { sqlite3_close(connection) }
    private var message: String { connection.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库" }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw StudyError.message(message) }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw StudyError.message(message) }
        return statement
    }
    func revision() throws -> Int {
        let stmt = try prepare("SELECT value FROM meta WHERE key='revision'")
        defer { sqlite3_finalize(stmt) }
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: return Int(sqlite3_column_int64(stmt, 0))
        case SQLITE_DONE: return 0
        default: throw StudyError.message(message)
        }
    }
    private func rows<T: Decodable>(_ name: String) throws -> [T] {
        let stmt = try prepare("SELECT body FROM records WHERE collection=? ORDER BY position")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, name, -1, transient)
        var result: [T] = []
        let decoder = JSONDecoder()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return result
            case SQLITE_ROW:
                guard let ptr = sqlite3_column_blob(stmt, 0) else { throw StudyError.message("数据库记录为空") }
                let body = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                result.append(try decoder.decode(T.self, from: body))
            default: throw StudyError.message(message)
            }
        }
    }
    func read() throws -> StudyData {
        try StudyData(exams: rows("exams"), pages: rows("pages"), questions: rows("questions"), attempts: rows("attempts"), sources: rows("sources"), paperSheets: rows("paperSheets"))
    }
    private func sync<T: Encodable & Identifiable & Equatable>(_ name: String, _ rows: [T], previous: [T]) throws where T.ID == UUID {
        let positions = Dictionary(uniqueKeysWithValues: previous.enumerated().map { ($1.id, $0) })
        let ids = Set(rows.map(\.id))
        guard ids.count == rows.count else { throw StudyError.message("题库记录编号重复。") }
        let remove = try prepare("DELETE FROM records WHERE collection=? AND id=?")
        defer { sqlite3_finalize(remove) }
        for old in previous where !ids.contains(old.id) {
            sqlite3_reset(remove)
            sqlite3_bind_text(remove, 1, name, -1, transient)
            sqlite3_bind_text(remove, 2, old.id.uuidString, -1, transient)
            guard sqlite3_step(remove) == SQLITE_DONE else { throw StudyError.message(message) }
        }
        let stmt = try prepare("INSERT OR REPLACE INTO records(collection,id,position,body) VALUES(?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        for (position,row) in rows.enumerated() {
            if let old = positions[row.id], old == position, previous[old] == row { continue }
            sqlite3_reset(stmt)
            try write(row, collection: name, at: position, using: stmt)
        }
    }

    private func write<T: Encodable & Identifiable>(
        _ row: T, collection: String, at position: Int, using stmt: OpaquePointer
    ) throws where T.ID == UUID {
        sqlite3_bind_text(stmt, 1, collection, -1, transient)
        sqlite3_bind_text(stmt, 2, row.id.uuidString, -1, transient)
        sqlite3_bind_int64(stmt, 3, Int64(position))
        let body = try JSONEncoder().encode(row)
        _ = body.withUnsafeBytes { sqlite3_bind_blob(stmt, 4, $0.baseAddress, Int32(body.count), transient) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StudyError.message(message) }
    }

    func append(_ attempt: Attempt, at position: Int, expected: Int) throws {
        try transaction(expected: expected) {
            let stmt = try prepare("INSERT INTO records(collection,id,position,body) VALUES(?,?,?,?)")
            defer { sqlite3_finalize(stmt) }
            try write(attempt, collection: "attempts", at: position, using: stmt)
        }
    }

    func save(
        _ data: StudyData, previous: StudyData, expected: Int,
        installAssets: () throws -> Void = {}, rollbackAssets: () throws -> Void = {}
    ) throws {
        try transaction(expected: expected, rollbackAssets: rollbackAssets) {
            try sync("exams",data.exams,previous:previous.exams)
            try sync("pages",data.pages,previous:previous.pages)
            try sync("questions",data.questions,previous:previous.questions)
            try sync("attempts",data.attempts,previous:previous.attempts)
            try sync("sources",data.sources,previous:previous.sources)
            try sync("paperSheets",data.paperSheets,previous:previous.paperSheets)
            try installAssets()
        }
    }

    private func transaction(
        expected: Int, rollbackAssets: () throws -> Void = {}, changes: () throws -> Void
    ) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            guard try revision() == expected else { throw StudyError.message("另一窗口已更新题库。请重新打开应用后重试。") }
            try changes()
            try execute("INSERT OR REPLACE INTO meta(key,value) VALUES('revision',\(expected + 1))")
            try execute("COMMIT")
        } catch {
            defer { try? execute("ROLLBACK") }
            try rollbackAssets()
            throw error
        }
    }
}

@MainActor final class StudyStore: ObservableObject {
    private(set) var data = StudyData()
    @Published var notice: String?
    var learningData: StudyData {
        var snapshot = evidence
        snapshot.attempts = projectedAttempts ?? data.attempts
        return snapshot
    }
    private(set) var coverageCounts = CoverageCounts()
    private var reports = [UUID: ExamCoverage]()
    private var evidence = StudyData()
    private var projectedAttempts: [Attempt]?
    private var blockedQuestionIDs = Set<UUID>()
    private var answeredDays = Set<AttemptDay>()

    private struct AttemptDay: Hashable {
        let questionID: UUID
        let parentID: UUID
        let day: Date

        init(questionID: UUID, parentID: UUID, date: Date) {
            self.questionID = questionID
            self.parentID = parentID
            day = StudyPlanner.calendar.startOfDay(for: date)
        }
        init(_ attempt: Attempt) {
            self.init(questionID: attempt.questionID, parentID: attempt.parentID, date: attempt.date)
        }
    }

    let root: URL
    private let db: StudyDatabase
    private var revision: Int
    private let fm = FileManager.default

    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        db = try StudyDatabase(url: root.appendingPathComponent("Study.sqlite"))
        revision = try db.revision()
        data = try db.read()
        if revision == 0 {
            data.sources = AuthoringSources.seed
            try db.save(data, previous: StudyData(), expected: 0)
            revision = 1
        }
        refreshEvidence(from: StudyData(), to: data)
        answeredDays = Set(data.attempts.map(AttemptDay.init))
    }

    func commit(_ next: StudyData) throws {
        try ExamScore.checkAttendanceChange(from: data, to: next)
        try persist(next)
    }

    private func persist(
        _ next: StudyData, installAssets: () throws -> Void = {}, rollbackAssets: () throws -> Void = {}
    ) throws {
        try db.save(next, previous: data, expected: revision, installAssets: installAssets, rollbackAssets: rollbackAssets)
        objectWillChange.send()
        revision += 1
        refreshEvidence(from: data, to: next)
        if data.attempts != next.attempts { answeredDays = Set(next.attempts.map(AttemptDay.init)) }
        data = next
    }

    func recordScreenAttempt(
        _ item: PlannedExercise, response: String, hinted: Bool, guessed: Bool,
        manualCorrect: Bool?, presentationID: UUID?, now: Date = Date()
    ) throws -> Attempt? {
        guard StudyPlanner.available(item, in: evidence),
              let draft = StudyPlanner.prepareAttempt(
                item, response: response, hinted: hinted, guessed: guessed, manualCorrect: manualCorrect,
                onPaper: false, in: data, now: now, presentationID: presentationID,
                alreadyAnswered: { questionID, parentID in
                    answeredDays.contains(AttemptDay(questionID: questionID, parentID: parentID, date: now))
                })
        else { return nil }
        let attempt = draft.attempt
        if let question = draft.newQuestion {
            var next = data
            next.questions.append(question)
            next.attempts.append(attempt)
            try commit(next)
            return attempt
        }
        try db.append(attempt, at: data.attempts.count, expected: revision)
        objectWillChange.send()
        revision += 1
        answeredDays.insert(AttemptDay(attempt))
        appendEvidence(for: attempt)
        data.attempts.append(attempt)
        return attempt
    }

    private func appendEvidence(for attempt: Attempt) {
        if blockedQuestionIDs.contains(attempt.parentID) || blockedQuestionIDs.contains(attempt.questionID) {
            if projectedAttempts == nil { projectedAttempts = data.attempts }
            evidence.excludedExposureAttempts.append(attempt)
            return
        }
        let resolved = attempt.resolvingOpenAnswer(with: evidence.questions.first { $0.id == attempt.questionID })
        if resolved != attempt && projectedAttempts == nil { projectedAttempts = data.attempts }
        projectedAttempts?.append(resolved)
    }

    func printPaperSheet(_ sheet: PracticeSheet, items: [PlannedExercise], run: () -> Bool) throws {
        var next = data
        var pending = sheet
        pending.pendingPrint = true
        for item in items where !next.questions.contains(where: { $0.id == item.id }) {
            next.questions.append(item.question)
        }
        next.paperSheets.append(pending)
        try commit(next)
        if run() {
            do { try confirmPaperPrint(sheet.id) }
            catch {
                throw StudyError.message(
                    "已提交打印。练习单 \(sheet.id.uuidString.prefix(6)) 已保存为待确认。重新打开题库后，可在「纸上练习单」确认已打印并回录。")
            }
        } else {
            do { try discardPendingPrint(sheet.id) }
            catch {
                throw StudyError.message("打印未完成。可在「纸上练习单」删除待确认的练习单。")
            }
        }
    }

    func confirmPaperPrint(_ id: UUID) throws {
        guard let index = data.paperSheets.firstIndex(where: { $0.id == id && $0.pendingPrint == true }) else { return }
        var next = data
        next.paperSheets[index].pendingPrint = nil
        try commit(next)
    }

    func discardPendingPrint(_ id: UUID) throws {
        var next = data
        next.paperSheets.removeAll { $0.id == id && $0.pendingPrint == true }
        if next.paperSheets.count != data.paperSheets.count { try commit(next) }
    }

    /// Recompute changed exam ledgers only. Practice attempts cannot change OCR or a paper's coverage.
    private func refreshEvidence(from previous: StudyData, to next: StudyData) {
        let beforeExams = Dictionary(uniqueKeysWithValues:previous.exams.map { ($0.id,$0) })
        let beforePages = Dictionary(grouping:previous.pages, by:\.examID)
        let nextPages = Dictionary(grouping:next.pages, by:\.examID)
        let beforeQuestions = Dictionary(grouping:previous.questions.filter { $0.parentID == nil },by:\.examID)
        let nextQuestions = Dictionary(grouping:next.questions.filter { $0.parentID == nil },by:\.examID)
        let examIDs = Set(next.exams.map(\.id))
        reports = reports.filter { examIDs.contains($0.key) }
        for exam in next.exams {
            if beforeExams[exam.id] != exam || beforePages[exam.id] != nextPages[exam.id]
                || beforeQuestions[exam.id] != nextQuestions[exam.id] || reports[exam.id] == nil {
                reports[exam.id] = ExamCoverage.report(exam:exam,in:next)
            }
        }
        var counts = CoverageCounts()
        // A restored older library can contain both an absence and verified paper responses.
        // Keep the original rows accessible for correction and exclude them from learning evidence.
        var blocked = Set(ExamScore.absenceConflicts(in: next).values.flatMap { $0 })
        for report in reports.values {
            counts.add(report.counts)
            for row in report.rows where row.state != .verified {
                blocked.formUnion(row.questions.map(\.id))
            }
        }
        coverageCounts = counts
        blockedQuestionIDs = blocked
        var evidence = next
        if !blocked.isEmpty {
            for i in evidence.questions.indices {
                let q = evidence.questions[i]
                if blocked.contains(q.id) || q.parentID.map(blocked.contains) == true {
                    evidence.questions[i].confirmed = false
                }
            }
            evidence.excludedExposureAttempts = evidence.attempts.filter { blocked.contains($0.parentID) || blocked.contains($0.questionID) }
            let excluded = Set(evidence.excludedExposureAttempts.map(\.id))
            evidence.attempts.removeAll { excluded.contains($0.id) }
        }
        let audioFiles = Set(next.questions.compactMap(\.audioFile))
        evidence.unavailableAudioFiles = audioFiles.filter { file in
            let url = fileURL(file)
            return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true
                || !fm.isReadableFile(atPath: url.path)
        }
        evidence.refreshOpenAnswerEvidence()
        projectedAttempts = evidence.attempts == next.attempts ? nil : evidence.attempts
        evidence.attempts = []
        self.evidence = evidence
    }

    @discardableResult func update(asset: PreparedStudyAsset? = nil, _ change: (inout StudyData) -> Void) -> Bool {
        do {
            var next = data
            change(&next)
            ExamCoverage.invalidateChangedPages(before:data,after:&next)
            let originals = Dictionary(uniqueKeysWithValues:data.questions.map{($0.id,$0)})
            for index in next.questions.indices {
                let q = next.questions[index]
                guard let before = originals[q.id] else { continue }
                let keyChanged = before.answer != q.answer
                let assessmentChanged = before.studentAnswer != q.studentAnswer || before.manualWrong != q.manualWrong || before.confirmed != q.confirmed
                guard keyChanged || assessmentChanged else { continue }
                next.questions[index].correctedAt = Date()
                if before.revisions == q.revisions {
                    next.questions[index].revisions.append("原答 " + before.studentAnswer + " / 参考 " + before.answer + " → 原答 " + q.studentAnswer + " / 参考 " + q.answer)
                }
                if keyChanged && !StudyPlanner.isWriting(q) && before.options == q.options {
                    for pos in next.attempts.indices where next.attempts[pos].questionID == q.id {
                        next.attempts[pos].correct = q.accepts(next.attempts[pos].response)
                    }
                }
            }
            if let asset, Self.assets(next).contains(asset.key) {
                if next == data && asset.matchesVerifiedFile(at: fileURL(asset.key)) { return true }
                try ExamScore.checkAttendanceChange(from: data, to: next)
                var installation: PreparedStudyAsset.Installation?
                try persist(next) {
                    installation = try asset.install(at: fileURL(asset.key), root: root)
                } rollbackAssets: {
                    try installation?.rollback()
                }
                installation?.commit()
            } else if next != data {
                try commit(next)
            }
            return true
        } catch { notice = error.localizedDescription; return false }
    }

    func fileURL(_ relative: String) -> URL {
        root.appendingPathComponent("Assets").appendingPathComponent(StudyAssets.safeComponent(relative) ? relative : ".invalid")
    }

    func prepareAsset(_ url: URL) async throws -> PreparedStudyAsset {
        try await Task.detached(priority: .userInitiated) { [root] in
            try PreparedStudyAsset(copying: url, into: root)
        }.value
    }

    // Used by synchronous demo fixture construction. Picked files use prepareAsset followed by update(asset:).
    func importFile(_ url: URL) throws -> String {
        let asset = try PreparedStudyAsset(copying: url, into: root)
        try asset.install(at: fileURL(asset.key), root: root)?.commit()
        return asset.key
    }

    private struct Archive: Codable {
        var version = 1
        var data: StudyData
        var hashes: [String:String]
    }
    private nonisolated static func assets(_ d: StudyData) -> Set<String> {
        Set(d.pages.map(\.file) + d.questions.compactMap(\.audioFile) + d.sources.compactMap(\.file))
    }
    func backup(to destination: URL) throws {
        let expected = revision
        try verifyBackupRevision(expected)
        let staging = Self.backupStaging(for: destination)
        defer { try? fm.removeItem(at: staging) }
        try Self.writeBackup(data, assets: root.appendingPathComponent("Assets"), to: staging)
        try finishBackup(staging, to: destination, expected: expected)
    }

    func backupInBackground(to destination: URL) async throws {
        let expected = revision
        try verifyBackupRevision(expected)
        let staging = Self.backupStaging(for: destination)
        defer { try? fm.removeItem(at: staging) }
        try await Task.detached(priority: .userInitiated) { [data, root] in
            try Self.writeBackup(data, assets: root.appendingPathComponent("Assets"), to: staging)
        }.value
        try Task.checkCancellation()
        try finishBackup(staging, to: destination, expected: expected)
    }

    private func verifyBackupRevision(_ expected: Int) throws {
        guard try db.revision() == expected else {
            throw StudyError.message("题库在备份期间有更新，请使用最新题库重新备份。")
        }
    }

    private func finishBackup(_ staging: URL, to destination: URL, expected: Int) throws {
        try verifyBackupRevision(expected)
        guard !fm.fileExists(atPath: destination.path) else { throw StudyError.message("同名备份已存在，请选择其他名称。") }
        try fm.moveItem(at: staging, to: destination)
    }

    private static func backupStaging(for destination: URL) -> URL {
        destination.deletingLastPathComponent().appendingPathComponent(".study-" + UUID().uuidString)
    }

    private nonisolated static func writeBackup(_ data: StudyData, assets: URL, to staging: URL) throws {
        let fm = FileManager.default
        let dir = staging.appendingPathComponent("Assets")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var hashes: [String:String] = [:]
        for file in Self.assets(data) {
            guard StudyAssets.safeComponent(file) else { throw StudyError.message("附件名无效") }
            let dest = dir.appendingPathComponent(file)
            try fm.copyItem(at: assets.appendingPathComponent(file).resolvingSymlinksInPath(), to: dest)
            let hash = try StudyAssets.digest(dest)
            guard file.components(separatedBy: ".").first == hash else {
                throw StudyError.message("附件校验失败，请重新导入原文件或从正常备份恢复。")
            }
            hashes[file] = hash
        }
        try JSONEncoder().encode(Archive(data:data, hashes:hashes)).write(to: staging.appendingPathComponent("manifest.json"), options:.atomic)
    }

    func restore(from source: URL) throws {
        let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        guard archive.version == 1, Set(archive.hashes.keys) == Self.assets(archive.data) else { throw StudyError.message("备份版本或附件清单不一致。") }
        let staging = root.appendingPathComponent(".restore-" + UUID().uuidString)
        try fm.createDirectory(at:staging, withIntermediateDirectories:false)
        var keepStaging = false
        defer { if !keepStaging { try? fm.removeItem(at:staging) } }
        let undo = staging.appendingPathComponent("previous")
        try fm.createDirectory(at:undo, withIntermediateDirectories:false)
        var repairs: [String] = []
        for (key, hash) in archive.hashes {
            guard StudyAssets.safeComponent(key) else { throw StudyError.message("备份附件名无效。") }
            let sourceFile = source.appendingPathComponent("Assets").appendingPathComponent(key)
            let info = try sourceFile.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  key.components(separatedBy: ".").first == hash else {
                throw StudyError.message("备份附件校验失败。")
            }
            let copy = staging.appendingPathComponent(key)
            try fm.copyItem(at:sourceFile, to:copy)
            guard try StudyAssets.digest(copy) == hash else { throw StudyError.message("备份附件与清单不符。") }
            if !StudyAssets.hasIndependentAsset(fileURL(key), digest: hash) { repairs.append(key) }
        }
        var installed: [String] = []
        try persist(archive.data) {
            for key in repairs {
                let target = fileURL(key)
                if fm.fileExists(atPath:target.path) {
                    try fm.copyItem(at:target,to:undo.appendingPathComponent(key))
                }
                try StudyAssets.rename(staging.appendingPathComponent(key), to:target)
                installed.append(key)
            }
        } rollbackAssets: {
            for key in installed.reversed() {
                let saved = undo.appendingPathComponent(key)
                do {
                    if fm.fileExists(atPath:saved.path) { try StudyAssets.rename(saved, to:fileURL(key)) }
                    else { try fm.removeItem(at:fileURL(key)) }
                } catch { keepStaging = true }
            }
            if keepStaging { throw StudyError.message("恢复未完成，附件回滚失败。恢复副本保存在 " + staging.path) }
        }
    }
}
