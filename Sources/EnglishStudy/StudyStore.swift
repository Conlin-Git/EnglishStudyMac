import Foundation
import Darwin
import Combine
import CryptoKit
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
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return result
            case SQLITE_ROW:
                guard let ptr = sqlite3_column_blob(stmt, 0) else { throw StudyError.message("数据库记录为空") }
                let body = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                result.append(try JSONDecoder().decode(T.self, from: body))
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
            sqlite3_bind_text(stmt, 1, name, -1, transient)
            sqlite3_bind_text(stmt, 2, row.id.uuidString, -1, transient)
            sqlite3_bind_int64(stmt, 3, Int64(position))
            let body = try JSONEncoder().encode(row)
            _ = body.withUnsafeBytes { sqlite3_bind_blob(stmt, 4, $0.baseAddress, Int32(body.count), transient) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw StudyError.message(message) }
        }
    }
    func save(_ data: StudyData, previous: StudyData, expected: Int, installAssets: () throws -> Void = {}) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            guard try revision() == expected else { throw StudyError.message("另一窗口已更新题库。请重新打开应用后重试。") }
            try sync("exams",data.exams,previous:previous.exams)
            try sync("pages",data.pages,previous:previous.pages)
            try sync("questions",data.questions,previous:previous.questions)
            try sync("attempts",data.attempts,previous:previous.attempts)
            try sync("sources",data.sources,previous:previous.sources)
            try sync("paperSheets",data.paperSheets,previous:previous.paperSheets)
            try execute("INSERT OR REPLACE INTO meta(key,value) VALUES('revision',\(expected + 1))")
            try installAssets()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}

@MainActor final class StudyStore: ObservableObject {
    @Published private(set) var data = StudyData()
    @Published var notice: String?
    private(set) var learningData = StudyData()
    private(set) var coverageCounts = CoverageCounts()
    private var reports = [UUID: ExamCoverage]()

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
    }

    func commit(_ next: StudyData) throws {
        try ExamScore.checkAttendanceChange(from: data, to: next)
        try persist(next)
    }

    private func persist(_ next: StudyData, installAssets: () throws -> Void = {}) throws {
        try db.save(next, previous: data, expected: revision, installAssets: installAssets)
        revision += 1
        refreshEvidence(from: data, to: next)
        data = next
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
        learningData = evidence
    }

    @discardableResult func update(_ change: (inout StudyData) -> Void) -> Bool {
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
            if next != data { try commit(next) }
            return true
        } catch { notice = error.localizedDescription; return false }
    }

    private static func safeComponent(_ file: String) -> Bool {
        !file.isEmpty && file != "." && file != ".." && !file.contains("/") && !file.contains("\0")
    }
    func fileURL(_ relative: String) -> URL {
        root.appendingPathComponent("Assets").appendingPathComponent(Self.safeComponent(relative) ? relative : ".invalid")
    }
    private func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private func install(_ staged: URL, at target: URL) throws {
        guard Darwin.rename(staged.path, target.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
    private func hasIndependentAsset(_ url: URL, digest expected: String) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true else { return false }
        return (try? digest(url)) == expected
    }
    func importFile(_ url: URL) throws -> String {
        let content = try digest(url)
        let ext = url.pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let key = ext.isEmpty ? content : content + "." + String(ext.prefix(12))
        let dest = fileURL(key)
        if !hasIndependentAsset(dest, digest: content) {
            let staging = dest.deletingLastPathComponent().appendingPathComponent(".tmp-" + UUID().uuidString)
            defer { try? fm.removeItem(at: staging) }
            try fm.copyItem(at: url.resolvingSymlinksInPath(), to: staging)
            guard try digest(staging) == content else { throw StudyError.message("附件在导入时发生变化，请重试。") }
            try install(staging, at: dest)
        }
        return key
    }

    private struct Archive: Codable {
        var version = 1
        var data: StudyData
        var hashes: [String:String]
    }
    private func assets(_ d: StudyData) -> Set<String> {
        Set(d.pages.map(\.file) + d.questions.compactMap(\.audioFile) + d.sources.compactMap(\.file))
    }
    func backup(to destination: URL) throws {
        guard !fm.fileExists(atPath: destination.path) else { throw StudyError.message("同名备份已存在，请选择其他名称。") }
        func verifyRevision() throws {
            guard try db.revision() == revision else {
                throw StudyError.message("其他窗口已更新题库，请重新打开后备份。")
            }
        }
        try verifyRevision()
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".study-" + UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        let dir = staging.appendingPathComponent("Assets")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var hashes: [String:String] = [:]
        for file in assets(data) {
            guard Self.safeComponent(file) else { throw StudyError.message("附件名无效") }
            let dest = dir.appendingPathComponent(file)
            try fm.copyItem(at: fileURL(file).resolvingSymlinksInPath(), to: dest)
            let hash = try digest(dest)
            guard file.components(separatedBy: ".").first == hash else {
                throw StudyError.message("附件校验失败，请重新导入原文件或从正常备份恢复。")
            }
            hashes[file] = hash
        }
        try JSONEncoder().encode(Archive(data:data, hashes:hashes)).write(to: staging.appendingPathComponent("manifest.json"), options:.atomic)
        try verifyRevision()
        try fm.moveItem(at: staging, to: destination)
    }

    func restore(from source: URL) throws {
        let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        guard archive.version == 1, Set(archive.hashes.keys) == assets(archive.data) else { throw StudyError.message("备份版本或附件清单不一致。") }
        let staging = root.appendingPathComponent(".restore-" + UUID().uuidString)
        try fm.createDirectory(at:staging, withIntermediateDirectories:false)
        var keepStaging = false
        defer { if !keepStaging { try? fm.removeItem(at:staging) } }
        let undo = staging.appendingPathComponent("previous")
        try fm.createDirectory(at:undo, withIntermediateDirectories:false)
        var repairs: [String] = []
        for (key, hash) in archive.hashes {
            guard Self.safeComponent(key) else { throw StudyError.message("备份附件名无效。") }
            let sourceFile = source.appendingPathComponent("Assets").appendingPathComponent(key)
            let info = try sourceFile.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  key.components(separatedBy: ".").first == hash else {
                throw StudyError.message("备份附件校验失败。")
            }
            let copy = staging.appendingPathComponent(key)
            try fm.copyItem(at:sourceFile, to:copy)
            guard try digest(copy) == hash else { throw StudyError.message("备份附件与清单不符。") }
            if !hasIndependentAsset(fileURL(key), digest: hash) { repairs.append(key) }
        }
        var installed: [String] = []
        do {
            try persist(archive.data) {
                for key in repairs {
                    let target = fileURL(key)
                    if fm.fileExists(atPath:target.path) {
                        try fm.copyItem(at:target,to:undo.appendingPathComponent(key))
                    }
                    try install(staging.appendingPathComponent(key), at:target)
                    installed.append(key)
                }
            }
        } catch {
            for key in installed.reversed() {
                let saved = undo.appendingPathComponent(key)
                do {
                    if fm.fileExists(atPath:saved.path) { try install(saved,at:fileURL(key)) }
                    else { try fm.removeItem(at:fileURL(key)) }
                } catch { keepStaging = true }
            }
            if keepStaging { throw StudyError.message("恢复未完成，附件回滚失败。恢复副本保存在 " + staging.path) }
            throw error
        }
    }
}
