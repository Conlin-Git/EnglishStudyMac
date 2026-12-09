import CryptoKit
import Darwin
import Foundation

enum StudyAssets {
    static func safeComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func rename(_ source: URL, to destination: URL) throws {
        guard Darwin.rename(source.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func hasIndependentAsset(_ url: URL, digest expected: String) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true else { return false }
        return (try? digest(url)) == expected
    }
}

/// A validated copy on the same filesystem, owned by the import or the editor draft.
final class PreparedStudyAsset: Sendable {
    let key: String
    let file: URL
    private let directory: URL
    private let checkedTarget: FileStamp?

    private struct FileStamp: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let changedSeconds: Int
        let changedNanos: Int
        let modifiedSeconds: Int
        let modifiedNanos: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
        }
    }

    init(copying url: URL, into root: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let source = url.resolvingSymlinksInPath()
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw StudyError.message("请选择可读取的附件文件。")
        }
        let hash = try StudyAssets.digest(source)
        let suffix = url.pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        key = suffix.isEmpty ? hash : hash + "." + String(suffix.prefix(12))
        directory = root.appendingPathComponent(".asset-" + UUID().uuidString)
        file = directory.appendingPathComponent(key)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try fm.copyItem(at: source, to: file)
            guard try StudyAssets.digest(file) == hash else {
                throw StudyError.message("附件在导入时发生变化，请重试。")
            }
            let target = root.appendingPathComponent("Assets").appendingPathComponent(key)
            if let before = FileStamp(target), StudyAssets.hasIndependentAsset(target, digest: hash),
               FileStamp(target) == before {
                checkedTarget = before
            } else {
                checkedTarget = nil
            }
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func matchesVerifiedFile(at target: URL) -> Bool {
        guard let checkedTarget else { return false }
        return FileStamp(target) == checkedTarget
    }

    func install(at target: URL, root: URL) throws -> Installation? {
        if matchesVerifiedFile(at: target) { return nil }
        let existing = FileStamp(target)

        let fm = FileManager.default
        let previous = root.appendingPathComponent(".asset-rollback-" + UUID().uuidString)
        let replacement = directory.appendingPathComponent("install-" + UUID().uuidString)
        var installed = false
        defer {
            try? fm.removeItem(at: replacement)
            if !installed { try? fm.removeItem(at: previous) }
        }
        if existing != nil { try fm.linkItem(at: target, to: previous) }
        try fm.linkItem(at: file, to: replacement)
        try StudyAssets.rename(replacement, to: target)
        installed = true
        return Installation(target: target, previous: existing == nil ? nil : previous)
    }

    struct Installation {
        let target: URL
        let previous: URL?

        func commit() {
            if let previous { try? FileManager.default.removeItem(at: previous) }
        }

        func rollback() throws {
            if let previous {
                do { try StudyAssets.rename(previous, to: target) }
                catch { throw StudyError.message("附件回滚失败。原文件保留在 " + previous.path) }
            } else {
                try FileManager.default.removeItem(at: target)
            }
        }
    }
}
