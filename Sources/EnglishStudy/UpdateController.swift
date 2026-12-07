import AppKit
import SwiftUI

@MainActor final class UpdateController: ObservableObject {
  @Published private(set) var busy = false
  private var manual = false
  private let defaults = UserDefaults.standard
  private let lastKey = "StudyLastReleaseCheck"
  private let skipKey = "StudySkippedRelease"
  private var current: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  func checkOnLaunch() async {
    let last = defaults.object(forKey: lastKey) as? Date ?? .distantPast
    guard Date().timeIntervalSince(last) >= 86_400 else { return }
    await check(userInitiated: false)
  }

  func check(userInitiated: Bool) async {
    if userInitiated { manual = true }
    guard !busy else { return }
    busy = true
    defer { busy = false; manual = false }
    do {
      let release = try await StudyRelease.fetch()
      let available = try release.available(after: current)
      defaults.set(Date(), forKey: lastKey)
      guard available else {
        if manual { _ = dialog("已是最新版本", "本机已安装拾题 \(current)。", ["好"]) }
        return
      }
      guard manual || defaults.string(forKey: skipKey) != release.tag_name else { return }
      let notes = String((release.body ?? "").prefix(1000))
      let canInstall = (try? release.archive()) != nil
      switch dialog("发现拾题 \(release.versionText)", "本机版本为 \(current)。\n\n" + notes,
                    [canInstall ? "安装并重新打开" : "查看发布页", "稍后", "跳过此版本"]) {
      case .alertFirstButtonReturn:
        if canInstall { try await install(release) }
        else { NSWorkspace.shared.open(StudyRelease.releasesPage) }
      case .alertThirdButtonReturn: defaults.set(release.tag_name, forKey: skipKey)
      default: break
      }
    } catch {
      if manual || error is InstallationIssue {
        if dialog("更新未完成", error.localizedDescription, ["好", "查看发布页"]) == .alertSecondButtonReturn {
          NSWorkspace.shared.open(StudyRelease.releasesPage)
        }
      }
    }
  }

  private struct InstallationIssue: LocalizedError {
    let errorDescription: String?
  }

  private func install(_ release: StudyRelease) async throws {
    let progress = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 64),
                           styleMask: [.titled], backing: .buffered, defer: false)
    progress.title = "正在更新拾题"
    let label = NSTextField(labelWithString: "正在下载并校验拾题 \(release.versionText)…")
    label.frame.origin = NSPoint(x: 20, y: 24)
    progress.contentView?.addSubview(label)
    progress.center()
    progress.orderFront(nil)
    defer { progress.close() }
    do {
      let fm = FileManager.default
      let target = Bundle.main.bundleURL.resolvingSymlinksInPath()
      guard target.pathExtension == "app", let id = Bundle.main.bundleIdentifier,
            fm.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
        throw UpdateIssue("当前位置无法替换应用。请从发布页下载安装包，放入「应用程序」后打开。")
      }
      let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: target, create: true)
      defer { try? fm.removeItem(at: folder) }
      let staged = try await release.stage(in: folder, bundleID: id)
      let relaunch = Process()
      relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
      relaunch.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open "$2""#,
                            "shiti-relaunch", String(ProcessInfo.processInfo.processIdentifier), target.path]
      try StudyRelease.exchange(staged, with: target)
      do { try relaunch.run() }
      catch {
        try StudyRelease.exchange(staged, with: target)
        throw error
      }
      try? fm.removeItem(at: folder)
      NSApp.terminate(nil)
    } catch { throw InstallationIssue(errorDescription: error.localizedDescription) }
  }

  private func dialog(_ title: String, _ message: String, _ buttons: [String]) -> NSApplication.ModalResponse {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    for name in buttons { alert.addButton(withTitle: name) }
    return alert.runModal()
  }
}
