import SwiftUI

/// A compact picker leaves the full detail width available in a narrow window.
/// Arrow navigation follows the same ordering as the list and the picker.
struct LearningBrowser<Item: Identifiable, Row: View, Detail: View>: View {
    let title: String
    let items: [Item]
    @Binding var selection: Item.ID?
    let name: (Item) -> String
    @ViewBuilder var row: (Item) -> Row
    @ViewBuilder var detail: (Item) -> Detail
    @FocusState private var listFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            if let current = items.first(where: { $0.id == selection }) ?? items.first {
                if geometry.size.width < 670 {
                    VStack(alignment: .leading, spacing: 16) {
                        StudySelect(
                            title, selection: Binding(get: { current.id }, set: { selection = $0 }),
                            options: items.map { ($0.id, name($0)) })
                        detail(current).id(current.id)
                    }
                } else {
                    HSplitView {
                        ScrollViewReader { reader in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    ForEach(items) { item in
                                        Button {
                                            selection = item.id
                                            listFocused = true
                                        } label: {
                                            row(item).frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 12).padding(.vertical, 8)
                                                .contentShape(Rectangle())
                                        }.studyRowButton(selected: item.id == current.id)
                                            .accessibilityLabel(name(item))
                                            .accessibilityAddTraits(item.id == current.id ? .isSelected : [])
                                            .id(item.id)
                                    }
                                }.padding(4)
                            }
                            .focusable().focused($listFocused)
                            .onKeyPress(.downArrow) { step(1, from: current, reader: reader) }
                            .onKeyPress(.upArrow) { step(-1, from: current, reader: reader) }
                        }.frame(minWidth: 168, idealWidth: 210, maxWidth: 260)
                        detail(current).id(current.id)
                    }
                }
            }
        }
    }
    private func step(_ direction: Int, from item: Item, reader: ScrollViewProxy) -> KeyPress.Result {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return .ignored }
        let next = items[max(0, min(items.count - 1, index + direction))]
        selection = next.id
        reader.scrollTo(next.id)
        return .handled
    }
}

struct LearningActions<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8, content: content).fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 8, content: content)
        }
    }
}
