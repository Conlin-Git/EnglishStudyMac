import SwiftUI

struct SourceQuestionsView: View {
  @EnvironmentObject private var store: StudyStore
  @Environment(\.dismiss) private var dismiss
  let source: ExamSource
  @State private var editing: StudyQuestion?
  private var questions: [StudyQuestion] {
    store.data.questions.filter {
      $0.sourceID == source.id && $0.origin == "真题" && $0.parentID == nil
        && $0.studentAnswer.isEmpty && $0.authorReview != "旧版 · 保留既往作答"
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(source.title).font(StudyUI.title).lineLimit(3)
      Text("核对题面和答案后，同考点的未做真题可加入练习。")
        .font(StudyUI.body).foregroundStyle(StudyUI.secondary)
      if questions.isEmpty {
        ContentUnavailableView("尚未录入题目", systemImage: "doc.text")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(questions) { q in
              Button {
                editing = q
              } label: {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 8) {
                    Text(q.number.isEmpty ? q.kind : q.number)
                      .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                    Text(q.prompt).font(StudyUI.body).lineLimit(2)
                  }
                  Spacer(minLength: 8)
                  Text(QuestionQuality.label(q, data: store.data))
                    .font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
                  Image(systemName: "chevron.right").foregroundStyle(StudyUI.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
              }.studyRowButton(selected: editing?.id == q.id)
            }
          }
        }
      }
      HStack(spacing: 8) {
        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("录入真题") {
          editing = StudyQuestion(
            skill: source.skills.first(where: { !["阅读理解", "听力", "写作"].contains($0) }) ?? "",
            origin: "真题", sourceID: source.id)
        }.studyPrimary()
      }
    }.padding(24).frame(width: 600, height: 460).studyTheme()
      .sheet(item: $editing) { DraftEditor(draft: $0) }
  }
}
