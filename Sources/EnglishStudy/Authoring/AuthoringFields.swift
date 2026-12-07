import SwiftUI

/// Keeps labels visible while long source notes and question text are being edited.
struct AuthoringField<Content: View>: View {
  let title: String
  let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(StudyUI.caption).foregroundStyle(StudyUI.secondary)
      content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct AuthoringNotice: View {
  let text: String

  var body: some View {
    if !text.isEmpty {
      Label {
        Text(text).textSelection(.enabled).studyHand().fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "exclamationmark.circle")
          .accessibilityHidden(true)
      }
      .font(StudyUI.body)
      .foregroundStyle(StudyUI.text)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    }
  }
}
