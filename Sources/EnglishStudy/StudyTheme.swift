import AppKit
import SwiftUI

enum StudyUI {
  private static func paperColor(_ rgb: Int) -> Color {
    Color(.sRGB, red:Double((rgb >> 16) & 255)/255, green:Double((rgb >> 8) & 255)/255, blue:Double(rgb & 255)/255, opacity:1)
  }
  static let background = paperColor(0xF2EFDF)
  static let surface = paperColor(0xFAF7ED)
  static let hover = paperColor(0xE8E5D6)
  static let selected = paperColor(0xDCD8C6)
  static let border = paperColor(0x656557)
  static let text = paperColor(0x24251F)
  static let secondary = paperColor(0x494A40)
  static let pressed = paperColor(0xD2CDBA)
  static let primaryHover = paperColor(0x393A32)
  static let title = Font.system(size: 27, weight: .semibold, design:.serif)
  static let section = Font.system(size: 17, weight: .semibold)
  static let body = Font.system(size: 14)
  static let caption = Font.system(size: 12)
  static let corner: CGFloat = 6
  static let controlHeight: CGFloat = 34

  static func feedbackAnimation(reduceMotion: Bool, duration: Double) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: duration)
  }
}

private struct ThemeModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
      .font(StudyUI.body)
      .foregroundStyle(StudyUI.text)
      .tint(StudyUI.text)
      .accentColor(StudyUI.text)
      .buttonStyle(StudyButtonStyle(kind: .standard))
      .textFieldStyle(StudyFieldStyle())
      .toggleStyle(StudyToggleStyle())
      .disclosureGroupStyle(StudyDisclosureStyle())
      .environment(\.colorScheme, .light)
      .preferredColorScheme(.light)
      .background(StudyUI.background)
  }
}

private enum StudyButtonKind { case primary, standard, row, card, segment }

private struct StudyButtonStyle: ButtonStyle {
  let kind: StudyButtonKind
  var selected = false
  var indicator: Namespace.ID?

  func makeBody(configuration: Configuration) -> some View {
    StudyButtonFace(configuration: configuration, kind: kind, selected: selected, indicator: indicator)
  }
}

private struct StudyFeedback<Value: Equatable>: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduced
  var value: Value
  var duration: Double
  func body(content: Content) -> some View {
    content.animation(StudyUI.feedbackAnimation(reduceMotion: reduced, duration: duration), value: value)
  }
}

private struct FocusMark: View {
  let visible: Bool
  var inverse = false
  var body: some View {
    Capsule().fill(inverse ? StudyUI.surface : StudyUI.text)
      .frame(width:18, height:2).padding(.bottom,2)
      .opacity(visible ? 1 : 0).accessibilityHidden(true).allowsHitTesting(false)
  }
}

private struct StudyButtonFace: View {
  let configuration: ButtonStyle.Configuration
  let kind: StudyButtonKind
  let selected: Bool
  let indicator: Namespace.ID?
  @Environment(\.isEnabled) private var enabled
  @Environment(\.isFocused) private var focused
  @State private var hovering = false
  private var fill: Color {
    if !enabled { return selected && kind != .segment ? StudyUI.selected : (kind == .standard || kind == .primary ? StudyUI.hover : .clear) }
    if kind == .primary {
      if configuration.isPressed { return StudyUI.secondary }
      return hovering ? StudyUI.primaryHover : StudyUI.text
    }
    if configuration.isPressed { return StudyUI.pressed }
    if selected && kind != .segment { return hovering ? StudyUI.pressed : StudyUI.selected }
    if kind == .segment && selected { return hovering ? StudyUI.pressed : StudyUI.selected }
    if hovering { return StudyUI.hover }
    return kind == .standard || kind == .card ? StudyUI.surface : .clear
  }

  var body: some View {
    let compact = kind == .primary || kind == .standard
    configuration.label
      .font(StudyUI.body.weight(kind == .primary || selected ? .semibold : .regular))
      .foregroundStyle(!enabled ? StudyUI.secondary : (kind == .primary ? StudyUI.surface : StudyUI.text))
      .padding(.horizontal, compact ? 12 : 0)
      .padding(.vertical, compact ? 5 : 0)
      .frame(minHeight:StudyUI.controlHeight)
      .background {
        let shape = RoundedRectangle(cornerRadius: kind == .card ? 9 : StudyUI.corner, style: .continuous)
        if selected, let indicator {
          shape.fill(fill).matchedGeometryEffect(id: "selected", in: indicator)
        } else {
          shape.fill(fill)
        }
      }
      .overlay(alignment:.bottom) { FocusMark(visible:focused && enabled, inverse:kind == .primary) }
      .contentShape(Rectangle())
      .focusEffectDisabled()
      .studyFeedback(hovering, duration:0.12)
      .studyFeedback(configuration.isPressed, duration:0.08)
      .studyFeedback(selected, duration:0.16)
      .onHover { hovering = $0 }
      .studyHand()
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct StudyFieldFrame: ViewModifier {
  @Environment(\.isEnabled) var enabled
  @FocusState private var focused: Bool
  @State private var hovering = false
  func body(content:Content) -> some View {
    content.focused($focused)
      .font(StudyUI.body).foregroundStyle(StudyUI.text)
      .padding(.horizontal,10).padding(.vertical,5)
      .frame(minHeight:StudyUI.controlHeight)
      .background(focused ? StudyUI.selected : (hovering && enabled ? StudyUI.hover : StudyUI.surface),
                  in:RoundedRectangle(cornerRadius:StudyUI.corner, style:.continuous))
      .overlay(alignment:.bottom) { FocusMark(visible:focused && enabled) }
      .studyFeedback(hovering, duration:0.12)
      .studyFeedback(focused, duration:0.12)
      .onHover { hovering = $0 }
      .studyHand()
  }
}
private struct StudyFieldStyle: TextFieldStyle {
  func _body(configuration: TextField<Self._Label>) -> some View {
    configuration.textFieldStyle(.plain).modifier(StudyFieldFrame())
  }
}
private struct StudyToggleStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
        configuration.label
      }.padding(.horizontal, 6).contentShape(Rectangle())
    }.studyRowButton(selected: configuration.isOn)
      .accessibilityRepresentation {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
      }
  }
}
private struct StudyDisclosureStyle: DisclosureGroupStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        configuration.isExpanded.toggle()
      } label: {
        HStack(spacing: 8) {
          Image(systemName:"chevron.right").font(StudyUI.caption)
            .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
            .studyFeedback(configuration.isExpanded)
          configuration.label
        }.padding(.horizontal, 4)
      }.studyRowButton()
      if configuration.isExpanded { configuration.content.padding(.leading, 16) }
    }
  }
}
extension View {
  func studyTheme() -> some View { modifier(ThemeModifier()) }
  func studyPrimary() -> some View { buttonStyle(StudyButtonStyle(kind: .primary)) }
  func studySecondary(selected: Bool = false) -> some View { buttonStyle(StudyButtonStyle(kind: .standard, selected: selected)) }
  func studyRowButton(selected:Bool = false) -> some View { buttonStyle(StudyButtonStyle(kind:.row, selected:selected)) }
  func studyCardButton(selected:Bool = false) -> some View { buttonStyle(StudyButtonStyle(kind:.card, selected:selected)) }
  func studyFeedback<Value:Equatable>(_ value:Value, duration:Double = 0.16) -> some View {
    modifier(StudyFeedback(value:value, duration:duration))
  }
  func studyDateInput() -> some View { modifier(StudyFieldFrame()) }
  func studyHand() -> some View {
    background(StudyCursorRegion().allowsHitTesting(false).accessibilityHidden(true))
  }
  func studyEditor() -> some View { scrollContentBackground(.hidden).modifier(StudyFieldFrame()) }
  func studyPanel() -> some View {
    padding(16).background(StudyUI.surface, in: RoundedRectangle(cornerRadius: 8))
  }
}

struct StudySelect<Value: Hashable>: View {
  private let title: String
  @Binding private var selection: Value
  private let options: [(Value, String)]
  @State private var open = false
  init(_ title: String, selection: Binding<Value>, options: [(Value, String)]) {
    self.title = title
    _selection = selection
    self.options = options
  }
  var body: some View {
    let label = options.first { $0.0 == selection }?.1 ?? "请选择"
    Button {
      open.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(label).lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down").font(StudyUI.caption)
      }
    }.studySecondary(selected: open).disabled(options.isEmpty)
      .help(title + " · " + label).accessibilityLabel(Text(title)).accessibilityValue(Text(label))
      .popover(isPresented: $open, arrowEdge: .bottom) {
        StudyChoiceList(title: title, selection: $selection, options: options) { open = false }
      }
  }
}
private struct StudyChoiceList<Value: Hashable>: View {
  let title: String
  @Binding var selection: Value
  let options: [(Value, String)]
  var close: () -> Void
  @FocusState private var target: Value?
  var body: some View {
    ScrollViewReader { reader in
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(options.indices, id: \.self) { i in
            let item = options[i]
            Button {
              selection = item.0
              close()
            } label: {
              HStack(spacing: 8) {
                Text(item.1).multilineTextAlignment(.leading)
                Spacer()
                if selection == item.0 { Image(systemName: "checkmark").accessibilityHidden(true) }
              }.padding(.horizontal, 8).frame(minHeight: StudyUI.controlHeight)
            }.studyRowButton(selected:selection == item.0).focused($target, equals: item.0).id(i)
          }
        }.padding(6)
      }.onAppear {
        let i = options.firstIndex { $0.0 == selection } ?? 0
        reader.scrollTo(i, anchor: .center)
        if options.indices.contains(i) { target = options[i].0 }
      }
      .onMoveCommand { direction in
        guard direction == .up || direction == .down, !options.isEmpty else { return }
        let i =
          options.firstIndex { $0.0 == target } ?? options.firstIndex { $0.0 == selection } ?? 0
        let next = min(max(0, i + (direction == .up ? -1 : 1)), options.count - 1)
        target = options[next].0
        reader.scrollTo(next)
      }
    }
    .frame(minWidth: 200, idealWidth: 280, maxWidth: 340)
    .frame(height: min(352, CGFloat(options.count) * 38 + 12))
    .accessibilityLabel(Text(title)).onExitCommand(perform: close).studyTheme()
  }
}
struct StudySegments<Value: Hashable>: View {
  let title: String
  @Binding var selection: Value
  let options: [(Value, String)]
  init(_ title: String, selection: Binding<Value>, options: [(Value, String)]) {
    self.title = title
    _selection = selection
    self.options = options
  }
  @Namespace private var indicator
  var body: some View {
    HStack(spacing:2) {
      ForEach(options.indices,id:\.self) { i in
        let item = options[i]
        let active = selection == item.0
        Button { selection = item.0 } label: {
          Text(item.1).lineLimit(1)
            .padding(.horizontal,12)
            .frame(minWidth:54, minHeight:StudyUI.controlHeight)
        }.buttonStyle(StudyButtonStyle(kind: .segment, selected: active, indicator: indicator))
      }
    }
    .padding(3)
    .background(StudyUI.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
    .studyFeedback(selection,duration:0.16)
    .accessibilityElement(children:.contain).accessibilityLabel(Text(title))
  }
}
struct StudyMenuAction {
  let title: String
  var enabled: Bool
  let action: () -> Void
  init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) {
    self.title = title
    self.enabled = enabled
    self.action = action
  }
}
struct StudyActionMenu: View {
  var title: String
  var icon: String?
  var actions: [StudyMenuAction]
  @State private var open = false
  init(_ title: String, icon: String? = nil, actions: [StudyMenuAction]) {
    self.title = title
    self.icon = icon
    self.actions = actions
  }
  var body: some View {
    Button {
      open.toggle()
    } label: {
      HStack(spacing: 8) {
        if let icon { Image(systemName: icon) }
        Text(title).lineLimit(1)
        Image(systemName: "chevron.down").font(StudyUI.caption)
      }
    }.studySecondary(selected: open).popover(isPresented: $open) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(actions.indices, id: \.self) { i in
          let item = actions[i]
          Button {
            open = false
            DispatchQueue.main.async { item.action() }
          } label: {
            Text(item.title).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
          }.studyRowButton().disabled(!item.enabled)
        }
      }.padding(8).frame(minWidth: 200).onExitCommand { open = false }.studyTheme()
    }
  }
}
