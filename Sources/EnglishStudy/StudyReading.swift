import SwiftUI

enum ReadingSize: Int, CaseIterable, Identifiable {
  case compact = 16
  case standard = 19
  case large = 22
  static let preference = "study.readingSize"
  var id: Self { self }
  var label: String {
    switch self {
    case .compact: return "紧凑 · 16 pt"
    case .standard: return "标准 · 19 pt"
    case .large: return "大字 · 22 pt"
    }
  }
}

private struct ReadingType: ViewModifier {
  @AppStorage(ReadingSize.preference) var size = ReadingSize.standard
  let emphasized: Bool
  func body(content: Content) -> some View {
    content
      .font(
        .system(
          size: CGFloat(size.rawValue), weight: emphasized ? .semibold : .regular, design: .serif)
      )
      .lineSpacing(CGFloat(size.rawValue) * 0.32)
      .foregroundStyle(StudyUI.text)
  }
}
extension View {
  func studyReading(emphasized: Bool = false) -> some View {
    modifier(ReadingType(emphasized: emphasized))
  }
}

struct ReadingMenu: Commands {
  @AppStorage(ReadingSize.preference) var size = ReadingSize.standard
  var body: some Commands {
    CommandMenu("阅读") {
      Picker("阅读字号", selection: $size) {
        ForEach(ReadingSize.allCases) { Text($0.label).tag($0) }
      }.pickerStyle(.inline)
    }
  }
}

struct StudyTextInput: View {
  let title: String
  @Binding var text: String
  var axis: Axis
  init(_ title: String, text: Binding<String>, axis: Axis = .horizontal) {
    self.title = title
    self._text = text
    self.axis = axis
  }
  var body: some View {
    TextField(
      title, text: $text, prompt: Text(title).foregroundColor(StudyUI.secondary), axis: axis)
  }
}
