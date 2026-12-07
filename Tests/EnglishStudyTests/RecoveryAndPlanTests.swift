import Foundation
import XCTest
@testable import EnglishStudy

final class MainQA: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    @MainActor private func fixture(_ parent: URL) throws -> (StudyStore, URL, URL, String) {
        let store = try StudyStore(root: parent.appendingPathComponent("library"))
        try SampleBook.prepare(store)
        let asset = try XCTUnwrap(store.data.pages.first?.file)
        let copy = parent.appendingPathComponent("original.png")
        try FileManager.default.copyItem(at: store.fileURL(asset), to: copy)
        let backup = parent.appendingPathComponent("backup")
        try store.backup(to:backup)
        return (store, copy, backup, asset)
    }
    @MainActor func testBackupRejectsCorruptAttachmentsBeforeReportingSuccess() throws {
        let root = try folder()
        let (store, _, _, key) = try fixture(root)
        try Data("truncated".utf8).write(to:store.fileURL(key))
        let output = root.appendingPathComponent("second-backup")
        XCTAssertThrowsError(try store.backup(to:output), "不应产出无法还原的备份")
        XCTAssertFalse(FileManager.default.fileExists(atPath:output.path))
    }
    @MainActor func testGoodBackupRepairsDamagedExistingPhoto() throws {
        let (store, original, backup, key) = try fixture(folder())
        try Data("truncated".utf8).write(to:store.fileURL(key))
        try store.restore(from:backup)
        XCTAssertEqual(try Data(contentsOf:store.fileURL(key)),try Data(contentsOf:original))
    }
    @MainActor func testReimportCanRepairCorruptPhoto() throws {
        let (store, original, _, key) = try fixture(folder())
        try Data("truncated".utf8).write(to:store.fileURL(key))
        XCTAssertEqual(try store.importFile(original),key)
        XCTAssertEqual(try Data(contentsOf:store.fileURL(key)),try Data(contentsOf:original))
    }
    @MainActor func testOlderOpenWindowCannotSilentlyBackUpSupersededState() throws {
        let root = try folder()
        let stale = try StudyStore(root:root.appendingPathComponent("library"))
        let active = try StudyStore(root:stale.root)
        try SampleBook.prepare(active)
        let backup = root.appendingPathComponent("backup")
        do { try stale.backup(to:backup) } catch { return }
        let target = try StudyStore(root:root.appendingPathComponent("target"))
        try target.restore(from:backup)
        XCTAssertEqual(target.data.exams,active.data.exams,"成功的备份须包含刚刚入库的原卷")
    }
    @MainActor func testRejectedRestoreLeavesNoPartialAssets() throws {
        let root = try folder()
        let (_, _, backup, _) = try fixture(root)
        let recipient = root.appendingPathComponent("target")
        let stale = try StudyStore(root:recipient)
        let newer = try StudyStore(root:recipient)
        var data = newer.data
        data.exams.append(Exam(name:"最新试卷"))
        try newer.commit(data)
        let assets = recipient.appendingPathComponent("Assets")
        let before = try FileManager.default.contentsOfDirectory(atPath:assets.path)
        XCTAssertThrowsError(try stale.restore(from:backup))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath:assets.path)),Set(before))
        XCTAssertEqual(try StudyStore(root:recipient).data.exams,data.exams)
    }
    @MainActor func testWeeklyPlanOffersMaterialsWhenAudioUnavailable() throws {
        let (store, _, _, _) = try fixture(folder())
        var data = store.data
        data.questions[0].kind = "听力"
        data.questions[0].skill = "辨认约定的实际日期"
        data.questions[0].audioFile = nil
        XCTAssertTrue(StudyPlanner.makePlan(data).isEmpty)
        let week = StudyWeek(data:data)
        XCTAssertFalse(week.days.contains { $0.title.hasPrefix("换材料独立作答") || $0.title.hasPrefix("迁移练习") },
                       "计划应先补原音和相应材料")
        XCTAssertTrue(week.days.contains { $0.action.contains("音频") || $0.action.contains("原音") })
    }
}
