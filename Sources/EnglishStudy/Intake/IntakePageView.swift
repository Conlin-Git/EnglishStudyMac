import AppKit
import SwiftUI

/// Scales the preview with its source aspect ratio, including when marking OMR centers.
struct IntakeImage: View {
  let page: PageAsset
  var onPoint: ((CGPoint) -> Void)? = nil
  var points: [CGPoint] = []
  @EnvironmentObject private var store: StudyStore
  @State private var bitmap: CGImage?
  @State private var problem = ""
  var body: some View {
    GeometryReader { g in
      if let bitmap {
        let scale = min(
          g.size.width / CGFloat(bitmap.width), g.size.height / CGFloat(bitmap.height))
        let size = CGSize(
          width: CGFloat(bitmap.width) * scale, height: CGFloat(bitmap.height) * scale)
        let preview = ZStack(alignment: .topLeading) {
          Image(decorative: bitmap, scale: 1).resizable().frame(
            width: size.width, height: size.height)
          ForEach(Array(points.enumerated()), id: \.offset) { i, point in
            ZStack {
              Circle().fill(StudyUI.background).overlay(
                Circle().strokeBorder(StudyUI.text, lineWidth: 1.5))
              Text(String(i + 1)).font(StudyUI.caption.weight(.bold)).foregroundStyle(StudyUI.text)
            }.frame(width: 20, height: 20)
              .position(x: point.x * size.width, y: point.y * size.height)
              .accessibilityLabel(i == 0 ? "第一个标点" : "第二个标点")
          }
        }.frame(width: size.width, height: size.height)
        Group {
          if let onPoint {
            preview.contentShape(Rectangle()).studyHand()
              .gesture(
                SpatialTapGesture().onEnded { tap in
                  guard size.width > 0, size.height > 0 else { return }
                  onPoint(
                    CGPoint(
                      x: max(0, min(1, tap.location.x / size.width)),
                      y: max(0, min(1, tap.location.y / size.height))))
                })
          } else {
            preview
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if problem.isEmpty {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Text(problem).foregroundStyle(StudyUI.secondary).padding()
      }
    }
    .task(id: page.id) {
      bitmap = nil
      problem = ""
      let url = store.fileURL(page.file)
      let idx = page.index
      do {
        let image = try await Task.detached(priority: .userInitiated) {
          try IntakeReader.image(url, index: idx, side: 1700)
        }.value
        if !Task.isCancelled { bitmap = image }
      } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    .background(StudyUI.surface, in: RoundedRectangle(cornerRadius: 7))
  }
}

struct IntakePageView: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  let pageID: UUID
  @State private var buffer = ""
  @State private var working = false
  @State private var message = ""
  @State private var calibrating = false
  @State private var confirmOCR: IntakeReader.OCRMode? = nil
  @State private var editing: StudyQuestion?
  private var page: PageAsset? { store.data.pages.first { $0.id == pageID } }
  var body: some View {
    Group {
      if let page {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 8) {
            VStack(alignment: .leading) {
              Text(page.name).font(StudyUI.section).lineLimit(1)
              Text(page.role + " · " + page.state).foregroundStyle(StudyUI.secondary)
            }
            Spacer()
            Button("打开原文件") { NSWorkspace.shared.open(store.fileURL(page.file)) }
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
          }
          HSplitView {
            IntakeImage(page: page).frame(minWidth: 230)
            ScrollView {
              VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                  Text("识别文字").font(StudyUI.body.weight(.semibold))
                  Spacer()
                  StudyActionMenu(
                    "重新识别", icon: "text.viewfinder",
                    actions: [
                      StudyMenuAction("普通识别") { confirmOCR = .page },
                      StudyMenuAction("等宽双栏（先左后右）") { confirmOCR = .twoColumns },
                      StudyMenuAction("校正透视后识别") { confirmOCR = .correctedPage },
                    ]
                  ).disabled(working)
                }
                TextEditor(text: $buffer).studyEditor().frame(minHeight: 220, idealHeight: 280)
                HStack(spacing: 8) {
                  Button("保存文字") { saveText(page) }.studyPrimary()
                  if page.role != "试卷" { Button("识别填涂网格") { calibrating = true } }
                  if working { ProgressView().controlSize(.small) }
                }
                if page.role == "试卷" {
                  let candidates = IntakeReader.candidates(buffer)
                  Text("候选小题（\(candidates.count)）").font(StudyUI.body.weight(.semibold))
                  if !candidates.isEmpty {
                    ScrollView(.horizontal) {
                      HStack(spacing: 8) {
                        ForEach(Array(candidates.enumerated()), id: \.offset) { _, c in
                          Button("第 \(c.number) 题") { draft(page, c) }
                        }
                      }
                    }
                  }
                  Button("从此页手工录题") { draft(page, nil) }
                } else {
                  Text("保存“21. B”这样的题号与选项后，在校对题目时可带入该页候选答案。").font(StudyUI.caption).foregroundStyle(
                    StudyUI.secondary)
                }
                if !message.isEmpty {
                  Text(message).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                }
              }.padding(.leading, 16)
            }.frame(minWidth: 300)
          }
        }.padding(24)
          .onAppear { buffer = page.text }
          .onChange(of: page.text) { old, new in if buffer == old { buffer = new } }
          .sheet(isPresented: $calibrating) {
            IntakeGrid(page: page) { extracted in
              buffer += (buffer.isEmpty ? "" : "\n") + extracted
              saveText(page)
              calibrating = false
            }
          }
          .confirmationDialog(
            "重新识别将用结果更新此页识别文字。",
            isPresented: Binding(get: { confirmOCR != nil }, set: { if !$0 { confirmOCR = nil } })
          ) {
            Button("重新识别") {
              let mode = confirmOCR ?? .page
              confirmOCR = nil
              runOCR(mode)
            }
            Button("取消", role: .cancel) { confirmOCR = nil }
          }
      } else {
        Text("找不到此页。")
      }
    }
    .frame(minWidth: 730, idealWidth: 950, minHeight: 470, idealHeight: 650)
    .studyTheme()
    .sheet(item: $editing) { IntakeQuestionEditor(question: $0) }
  }

  private func runOCR(_ mode: IntakeReader.OCRMode) {
    working = true
    Task {
      await IntakeJobs.recognize(pageID, store: store, mode: mode)
      if let page {
        buffer = page.text
        message = page.state
      }
      working = false
    }
  }
  private func saveText(_ page: PageAsset) {
    let ok = store.update { d in
      if let i = d.pages.firstIndex(where: { $0.id == page.id }) {
        if d.pages[i].text != buffer, let e = d.exams.firstIndex(where: { $0.id == page.examID }) {
          d.exams[e].checkedMaterialPageIDs?.removeAll { $0 == page.id }
        }
        d.pages[i].text = buffer
        d.pages[i].state = "已校对文字"
      }
    }
    if ok { message = "本页文字已保存。" }
  }
  private func draft(_ page: PageAsset, _ c: IntakeCandidate?) {
    var question = StudyQuestion(
      examID: page.examID, number: c?.number ?? "", kind: c?.kind ?? "阅读理解",
      passage: c?.passage ?? "", prompt: c?.body ?? "",
      options: c?.options ?? [], pageIDs: [page.id])
    if let candidate = c,
      let existing = store.data.questions.first(where: {
        $0.examID == page.examID && ExamCoverage.normalizedNumber($0.number) == candidate.number && $0.pageIDs.contains(page.id)
          && $0.parentID == nil
      })
    {
      question = existing
    }
    editing = question
  }
}

private struct IntakeGrid: View {
  let page: PageAsset
  let save: (String) -> Void
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  @State private var across = false
  @State private var first = 1
  @State private var rows = 5
  @State private var columns = 4
  @State private var points: [CGPoint] = []
  @State private var output = ""
  @State private var error = ""
  @State private var working = false
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 8) {
        Text("校准一组填涂格").font(StudyUI.section)
        Spacer()
        Button("关闭") { dismiss() }
      }
      Text("选择网格方向。在图上点第一题 A 的中心，再点最后一题最后一个选项的中心。分组的答题卡逐组读取。").foregroundStyle(StudyUI.secondary)
      HStack(spacing: 8) {
        StudySegments("布局", selection: $across, options: [(false, "每题一行"), (true, "每题一列")])
        Spacer()
        Button("重新标点") {
          points = []
          output = ""
        }
      }
      HStack(spacing: 8) {
        IntakeGridCount(label: "起始题号", value: $first, range: 1...999)
        IntakeGridCount(label: "题数", value: $rows, range: 1...100)
        IntakeGridCount(label: "每题选项", value: $columns, range: 2...7)
      }
      HSplitView {
        IntakeImage(
          page: page,
          onPoint: { p in
            if points.count == 2 { points = [] }
            points.append(p)
            output = ""
          }, points: points
        ).frame(minWidth: 320)
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            Text("候选答案").font(StudyUI.body.weight(.semibold))
            Text("“?” 表示空涂、模糊或多涂，请对照原图修改。").font(StudyUI.caption)
            TextEditor(text: $output).studyEditor().frame(minHeight: 112, idealHeight: 190)
            if !error.isEmpty {
              Label(error, systemImage: "exclamationmark.circle").foregroundStyle(StudyUI.text)
                .font(StudyUI.caption)
            }
            Button("读取填涂") { read() }.disabled(points.count != 2 || working)
            Button("追加到本页文字") { save(output) }.studyPrimary().disabled(output.isEmpty || working)
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16)
        }.frame(minWidth: 200, idealWidth: 250)
      }
    }.padding(24).frame(minWidth: 740, idealWidth: 900, minHeight: 480, idealHeight: 640)
      .studyTheme()
      .onChange(of: [first, rows, columns]) { _, _ in output = "" }
      .onChange(of: across) { _, _ in
        points = []
        output = ""
      }
  }
  private func read() {
    let url = store.fileURL(page.file)
    let p = points
    let r = rows
    let c = columns
    let s = first
    let index = page.index
    let a = across
    working = true
    error = ""
    Task {
      do {
        let result = try await Task.detached {
          try IntakeReader.marks(
            IntakeReader.image(url, index: index, side: 2200), first: p[0], last: p[1], rows: r,
            columns: c, start: s, questionsAcross: a)
        }.value
        if p == points && r == rows && c == columns && s == first && a == across { output = result }
      } catch { self.error = error.localizedDescription }
      working = false
    }
  }
}

private struct IntakeGridCount: View {
  let label: String
  @Binding var value: Int
  let range: ClosedRange<Int>

  var body: some View {
    HStack(spacing: 8) {
      Text(label).font(StudyUI.body)
      Button {
        value -= 1
      } label: {
        Image(systemName: "minus")
      }
      .studySecondary()
      .accessibilityLabel(Text("减少" + label))
      .disabled(value <= range.lowerBound)
      Text(String(value)).font(StudyUI.body.monospacedDigit())
        .frame(minWidth: 26)
      Button {
        value += 1
      } label: {
        Image(systemName: "plus")
      }
      .studySecondary()
      .accessibilityLabel(Text("增加" + label))
      .disabled(value >= range.upperBound)
    }.accessibilityElement(children: .contain)
  }
}
