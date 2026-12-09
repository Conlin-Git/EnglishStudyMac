#if !arch(arm64)
#error("拾题需要 Apple 芯片（arm64）。")
#endif

import AppKit
import SwiftUI

@MainActor final class AppHost: ObservableObject {
  @Published var store: StudyStore?
  @Published var error = ""
  @Published var demo = false
  let base: URL
  init(libraryRoot: URL? = nil) {
    base =
      libraryRoot
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("cn.conlin.StudyFolio.Review", isDirectory: true)
    open(false)
  }
  func open(_ demo: Bool) {
    do {
      let next = try StudyStore(root: base.appendingPathComponent(demo ? "Demo" : "Library"))
      if demo { try SampleBook.prepareProfile(next) }
      self.demo = demo
      self.store = next
      self.error = ""
    } catch { self.error = error.localizedDescription }
  }
}
@main struct StudyFolioApp: App {
  @StateObject private var host = AppHost()
  @StateObject private var updates = UpdateController()
  var body: some Scene {
    Window("拾题 · 高三英语", id: "main") {
      Group {
        if let store = host.store {
          ShellView(host: host)
            .id(ObjectIdentifier(store))
            .environmentObject(store)
            .alert(
              "无法完成操作",
              isPresented: Binding(
                get: { store.notice != nil || !host.error.isEmpty },
                set: {
                  if !$0 {
                    store.notice = nil
                    host.error = ""
                  }
                })
            ) {
              Button("知道了") {
                store.notice = nil
                host.error = ""
              }
            } message: {
              Text(store.notice ?? host.error)
            }
        } else {
          VStack(spacing: 16) {
            Text("打开题库时遇到问题").font(StudyUI.section)
            Text(host.error).textSelection(.enabled).studyHand()
            Button("重新打开") { host.open(false) }
          }.padding()
        }
      }.frame(minWidth: 980, minHeight: 650)
        .studyTheme()
        .task { await updates.checkOnLaunch() }
        .background(StudyWindowSurface().accessibilityHidden(true))
    }
    .defaultSize(width: 1220, height: 800)
    .commands {
      ReadingMenu()
      CommandGroup(after: .appInfo) {
        Button(updates.busy ? "正在检查或安装更新…" : "检查更新…") {
          Task { await updates.check(userInitiated: true) }
        }
      }
      CommandGroup(replacing: .newItem) {}
      CommandGroup(replacing: .help) {
        Button("学生体验与教学复核") {
          if let file = Bundle.main.url(forResource: "教学复核记录", withExtension: "txt") {
            NSWorkspace.shared.open(file)
          }
        }
        Button("界面规范") {
          if let file = Bundle.main.url(forResource: "界面规范", withExtension: "txt") {
            NSWorkspace.shared.open(file)
          }
        }
        Button("拾题使用指南") {
          if let file = Bundle.main.url(forResource: "使用指南", withExtension: "txt") {
            NSWorkspace.shared.open(file)
          }
        }
      }
    }
  }
}

enum Route: String, CaseIterable, Identifiable {
  case home = "学习概览"
  case plan = "七天学习单"
  case practice = "今日练习"
  case library = "错题库"
  case weakness = "个人薄弱点"
  case report = "成绩与学习周报"
  case intake = "试卷与答题卡"
  case author = "真题与出题"
  var id: Self { self }
  var icon: String {
    switch self {
    case .home: return "house"
    case .plan: return "calendar"
    case .practice: return "pencil.and.list.clipboard"
    case .library: return "books.vertical"
    case .report: return "chart.bar.xaxis"
    case .weakness: return "scope"
    case .intake: return "doc.viewfinder"
    case .author: return "square.and.pencil"
    }
  }
}
struct ShellView: View {
  @ObservedObject var host: AppHost
  @EnvironmentObject private var store: StudyStore
  @State private var route: Route = .home
  @State private var focusID: UUID?
  @State private var shortPractice: ShortPractice?
  @State private var focusExamID: UUID?
  @State private var restoreURL: URL?
  @State private var backingUp = false

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
          Image(systemName: "book.closed.fill").font(StudyUI.section)
          Text("拾题").font(StudyUI.section)
        }.padding(.horizontal, 12).padding(.top, 8)
        ScrollView {
          VStack(alignment: .leading, spacing: 24) {
            navigationSection("学生", [.home, .weakness, .plan, .practice, .report])
            navigationSection("试卷与备课", [.intake, .library, .author])
          }
        }
        Divider()
        StudyActionMenu(
          host.demo ? "演示题库" : "我的本地题库", icon: "externaldrive",
          actions: [
            StudyMenuAction(host.demo ? "返回我的题库" : "打开独立演示题库") { host.open(!host.demo) },
            StudyMenuAction(backingUp ? "正在备份题库…" : "备份当前题库…") { saveBackup() },
            StudyMenuAction("恢复题库备份…") { pickRestore() },
          ])
      }.padding(12).frame(width: 182).background(StudyUI.background)
      Rectangle().fill(StudyUI.border).frame(width: 1)
      VStack(alignment: .leading, spacing: 0) {
        if host.demo || (route == .practice && focusID != nil) {
          HStack(spacing: 8) {
            if host.demo { Label("演示题库", systemImage: "play.rectangle").font(StudyUI.caption) }
            Spacer()
            if route == .practice, focusID != nil { Button("返回今日安排") { focusID = nil } }
            if host.demo { Button("退出演示") { host.open(false) } }
          }.padding(.horizontal, 24).padding(.vertical, 4)
          Divider()
        }
        Group {
          switch route {
          case .home:
            HomeView(
              demo: host.demo, openDemo: { host.open(true) }, select: { route = $0 },
              openExam: {
                focusExamID = $0
                route = .intake
              },
              startShort: { task in
                shortPractice = task
                focusID = nil
                route = .practice
              },
              findMaterial: { id in
                focusID = id
                route = .author
              }, restoreBackup: pickRestore)
          case .plan:
            WeeklyPlanView(
              openPractice: {
                focusID = $0
                route = .practice
              }, openCoverage: { route = .intake },
              openAuthor: {
                focusID = $0
                route = .author
              }, openDaily: {
                focusID = nil
                shortPractice = nil
                route = .practice
              })
          case .weakness:
            WeaknessView(
              onPractice: {
                focusID = $0
                route = .practice
              },
              onAuthor: {
                focusID = $0
                route = .author
              })
          case .practice: PracticeView(focusID: focusID, shortPractice: shortPractice)
          case .library: LibraryView()
          case .report:
            ReportView(
              openIntake: { route = .intake },
              openPractice: { id in
                focusID = id
                route = .practice
              },
              openExam: { id in
                focusExamID = id
                route = .intake
              })
          case .intake: IntakeView(focusExamID: focusExamID)
          case .author: AuthoringView(focusID: focusID)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
    .onChange(of: route) { _, next in
      if next != .practice && next != .author { focusID = nil }
      if next != .practice { shortPractice = nil }
      if next != .intake { focusExamID = nil }
    }
    .confirmationDialog(
      "用所选备份替换当前题库？",
      isPresented: Binding(get: { restoreURL != nil }, set: { if !$0 { restoreURL = nil } }),
      presenting: restoreURL
    ) { url in
      Button("恢复这份备份", role: .destructive) {
        do {
          try store.restore(from: url)
          route = .home
        } catch { store.notice = error.localizedDescription }
        restoreURL = nil
      }
    } message: { _ in
      Text("当前试卷、作答和进度将被替换。可先从左下角菜单备份。")
    }
  }
  private func navigationSection(_ title: String, _ entries: [Route]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(StudyUI.caption).foregroundStyle(StudyUI.secondary).padding(.leading, 12)
      ForEach(entries) { page in
        Button {
          focusID = nil
          shortPractice = nil
          focusExamID = nil
          route = page
        } label: {
          HStack(spacing: 8) {
            Image(systemName: page.icon).frame(width: 18)
            Text(page.rawValue)
          }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        }.studyRowButton(selected: route == page)
      }
    }
  }
  private func saveBackup() {
    guard !backingUp else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue =
      "拾题备份-"
      + DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
      .replacingOccurrences(of: "/", with: "-")
    panel.prompt = "保存备份"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    backingUp = true
    Task { [store] in
      defer { backingUp = false }
      do {
        try await store.backupInBackground(to: url)
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } catch { store.notice = error.localizedDescription }
    }
  }
  private func pickRestore() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "选择备份文件夹"
    if panel.runModal() == .OK { restoreURL = panel.url }
  }
}

private struct StudyWindowSurface: NSViewRepresentable {
  func makeNSView(context: Context) -> Surface { Surface() }
  func updateNSView(_ view: Surface, context: Context) {}
  final class Surface: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.backgroundColor = NSColor(StudyUI.background)
      window?.titlebarAppearsTransparent = true
      window?.appearance = NSAppearance(named: .aqua)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
}
