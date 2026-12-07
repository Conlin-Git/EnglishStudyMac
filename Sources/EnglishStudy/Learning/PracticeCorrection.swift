import SwiftUI

/// Personal recollection after checking a response; never used in grading or mastery.
struct PracticeReflection: Codable, Equatable {
  var evidence: String
  var nextAction: String

  init?(evidence: String, nextAction: String) {
    self.evidence = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
    self.nextAction = nextAction.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !self.evidence.isEmpty || !self.nextAction.isEmpty else { return nil }
  }
}

extension Attempt {
  var needsCorrection: Bool { !correct || guessed || hinted || reflection != nil }

  func feedbackTitle(for question: StudyQuestion) -> String {
    let outcome: String
    if StudyPlanner.isWriting(question) {
      outcome = correct ? "人工核对 · 达到本题要求" : "人工核对 · 仍需改写"
    } else {
      outcome = correct ? "答对了" : "答错了"
    }
    return [outcome, guessed ? "猜答" : nil, hinted ? "看过提示" : nil].compactMap { $0 }.joined(
      separator: " · ")
  }
}

struct PracticeCorrection: Identifiable {
  let attempt: Attempt
  let question: StudyQuestion
  let root: StudyQuestion
  var id: UUID { attempt.id }

  static func entries(in data: StudyData) -> [Self] {
    let questions = Dictionary(uniqueKeysWithValues: data.questions.map { ($0.id, $0) })
    return data.attempts.compactMap { a in
      candidate(a, question: questions[a.questionID], root: questions[a.parentID], data: data)
    }.sorted { $0.attempt.date > $1.attempt.date }
  }

  static func entry(_ id: UUID, in data: StudyData) -> Self? {
    guard let a = data.attempts.first(where: { $0.id == id }) else { return nil }
    return candidate(
      a, question: data.questions.first { $0.id == a.questionID },
      root: data.questions.first { $0.id == a.parentID }, data: data)
  }

  private static func candidate(
    _ a: Attempt, question: StudyQuestion?, root: StudyQuestion?, data: StudyData
  ) -> Self? {
    // A corrected skill classification may remove mastery credit. The original note still
    // belongs to this response, provided both the source and the submitted version remain valid.
    guard a.needsCorrection, let question, let root, QuestionQuality.eligible(root, data: data),
      QuestionQuality.assessableVersion(a, question: question, data: data)
    else { return nil }
    return Self(attempt: a, question: question, root: root)
  }

  static func answer(_ value: String, for q: StudyQuestion) -> String {
    let choice = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard let index = q.options.indices.first(where: { optionLabel($0) == choice }) else {
      return value
    }
    return choice + ". " + q.options[index]
  }

  var displayedResponse: String {
    if let text = attempt.submittedChoiceText {
      return attempt.response.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() + ". " + text
    }
    // A legacy row stored only the letter. Never infer historical wording from an edited question.
    if !question.options.isEmpty && question.correctedAt > attempt.date { return attempt.response }
    return Self.answer(attempt.response, for:question)
  }

}

extension StudyStore {
  /// Only edit the note on the original attempt, preserving every grading field and its timestamp.
  func saveCorrection(_ reflection: PracticeReflection, for attemptID: UUID) -> Bool {
    guard PracticeCorrection.entry(attemptID, in: learningData) != nil,
      let index = data.attempts.firstIndex(where: { $0.id == attemptID })
    else {
      notice = "本题正在重新核对，暂不能保存订正。"
      return false
    }
    return update { $0.attempts[index].reflection = reflection }
  }
}

struct PracticeCorrectionShelf: View {
  @State private var presented = false
  var body: some View {
    Button("订正本", systemImage: "note.text") { presented = true }
      .sheet(isPresented: $presented) { PracticeCorrectionList() }
  }
}

private struct PracticeCorrectionList: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  @State private var selected: PracticeCorrection?
  @State private var pendingOnly = false

  var body: some View {
    let all = PracticeCorrection.entries(in: store.learningData)
    let reviews = pendingOnly ? all.filter { $0.attempt.reflection == nil } : all
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("我的订正本").font(StudyUI.section)
        Spacer()
        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      StudySegments("订正进度", selection: $pendingOnly, options: [(false, "全部"), (true, "待补写")])
      if reviews.isEmpty {
        ContentUnavailableView(
          pendingOnly ? "没有待补写的订正" : "暂无可复盘的练习",
          systemImage: "note.text",
          description: Text("错答、猜答或看过提示的练习会出现在这里。"))
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(reviews) { item in
              Button {
                selected = item
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Text(item.question.prompt).lineLimit(2).multilineTextAlignment(.leading)
                  Text(
                    item.attempt.date.formatted(date: .abbreviated, time: .shortened)
                      + " · " + item.root.skill + " · "
                      + item.attempt.feedbackTitle(for: item.question)
                  )
                  .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                  if let note = item.attempt.reflection {
                    if !note.evidence.isEmpty {
                      Text("我的依据或障碍　" + note.evidence)
                        .font(StudyUI.body).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    if !note.nextAction.isEmpty {
                      Text("下次动作　" + note.nextAction)
                        .font(StudyUI.body.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Text("查看或修改订正").font(StudyUI.caption)
                  } else {
                    Text("待补写").font(StudyUI.caption)
                  }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
              }.studyCardButton()
            }
          }
        }
      }
    }.padding(24).frame(minWidth: 450, idealWidth: 600, minHeight: 360, idealHeight: 530)
      .studyTheme()
      .sheet(item: $selected) { PracticeCorrectionEditor(attemptID: $0.id) }
  }
}

struct PracticeCorrectionEditor: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  let attemptID: UUID
  @State private var evidence = ""
  @State private var nextAction = ""
  @State private var error = ""

  var body: some View {
    let item = PracticeCorrection.entry(attemptID, in: store.learningData)
    let reflection = PracticeReflection(evidence: evidence, nextAction: nextAction)
    VStack(alignment: .leading, spacing: 16) {
      Text("一句订正").font(StudyUI.section)
      if let item {
        let guide = CorrectionGuide.forQuestion(item.question)
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
              Text(item.attempt.mode + " · " + item.attempt.feedbackTitle(for: item.question))
                .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
              Text(item.question.prompt).studyReading(emphasized:true)
              Text("我的作答　" + item.displayedResponse)
                .textSelection(.enabled).studyHand()
              Text("当前参考　" + PracticeCorrection.answer(item.question.answer, for: item.question))
                .textSelection(.enabled).studyHand()
            }
            DisclosureGroup("重看材料、选项与解析") {
              VStack(alignment: .leading, spacing: 8) {
                if StudyPlanner.isListening(item.question), let file = item.question.audioFile {
                  LearningAudioView(url: store.fileURL(file))
                }
                if !item.question.passage.isEmpty { reviewText(item.question.passage) }
                ForEach(item.question.options.indices, id: \.self) { i in
                  reviewText(optionLabel(i) + ". " + item.question.options[i])
                }
                if !item.question.explanation.isEmpty { reviewText(item.question.explanation) }
              }
            }
            VStack(alignment: .leading, spacing: 8) {
              Text("我的依据或障碍").font(StudyUI.body.weight(.semibold))
              Text(guide.evidence).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
              StudyTextInput("用自己的话写一句", text: $evidence, axis: .vertical).lineLimit(2...5)
            }
            VStack(alignment: .leading, spacing: 8) {
              Text("下次遇到同类题，我先做什么？").font(StudyUI.body.weight(.semibold))
              Text(guide.action).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
              StudyTextInput("写一个自己能执行的动作", text: $nextAction, axis: .vertical).lineLimit(1...4)
            }
            DisclosureGroup("看另一道题的订正示例") {
              Text(guide.example).font(StudyUI.body)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
            Text("可以只填一项，也可以课后从订正本补写。")
              .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
            if !error.isEmpty { Text(error) }
          }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
          Spacer()
          Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
          Button("保存订正") {
            guard let reflection else { return }
            if store.saveCorrection(reflection, for: attemptID) {
              dismiss()
            } else {
              error = store.notice ?? "无法保存，请重试。"
            }
          }.studyPrimary().disabled(reflection == nil)
        }
      } else {
        Text("这次作答对应的题目需要重新核对。").foregroundStyle(StudyUI.secondary)
        Button("关闭") { dismiss() }
      }
    }.padding(24).frame(minWidth: 440, idealWidth: 590, minHeight: 430, idealHeight: 540)
      .studyTheme()
      .onAppear {
        evidence = item?.attempt.reflection?.evidence ?? ""
        nextAction = item?.attempt.reflection?.nextAction ?? ""
      }
  }

  private func reviewText(_ text: String) -> some View {
    Text(text).studyReading().fixedSize(horizontal: false, vertical: true).textSelection(.enabled).studyHand()
  }
}
