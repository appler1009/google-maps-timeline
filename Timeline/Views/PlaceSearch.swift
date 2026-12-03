import SwiftUI
import CoreLocation

// The pieces shared by the sheets that search for a place: Add a Stay, Move
// Stay, Set Location.

/// The search field at the top of each sheet.
struct PlaceSearchField: View {
    let prompt: String
    @Binding var query: String
    let suggester: PlaceNameSuggester
    var focus: FocusState<Bool>.Binding
    let identifier: String
    var onEscape: () -> Void

    var body: some View {
        TextField(prompt, text: $query)
            .focused(focus)
            .submitLabel(.search)
            .accessibilityIdentifier(identifier)
            .onKeyPress(.escape) {
                onEscape()
                return .handled
            }
            .onChange(of: query) { _, value in
                suggester.updateQuery(value)
            }
    }
}

/// "Looking up nearby places…" while the first results load, then the results.
struct PlaceSuggestionSections: View {
    let suggester: PlaceNameSuggester
    let identifier: String
    /// A second line under the name, such as the address.
    var detail: (PlaceNameSuggestion) -> String? = { _ in nil }
    var onRowAppear: (PlaceNameSuggestion) -> Void = { _ in }
    var onChoose: (PlaceNameSuggestion) -> Void

    var body: some View {
        if suggester.isLoading && suggester.suggestions.isEmpty {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking up nearby places…").foregroundStyle(Palette.muted)
                }
            }
        }
        if !suggester.suggestions.isEmpty {
            Section("Suggestions") {
                ForEach(suggester.suggestions) { suggestion in
                    Button {
                        onChoose(suggestion)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.title).foregroundStyle(Palette.parchment)
                            if let detail = detail(suggestion) {
                                Text(detail).font(.caption).foregroundStyle(Palette.muted)
                            }
                            if let subtitle = suggestion.subtitle, !subtitle.isEmpty {
                                Text(subtitle).font(.caption).foregroundStyle(Palette.muted)
                            }
                        }
                        .fillsSuggestionRow()
                    }
                    .suggestionButtonStyle()
                    .accessibilityIdentifier(identifier)
                    .onAppear { onRowAppear(suggestion) }
                }
            }
        }
    }
}

extension View {
    /// A place-search sheet, shown while `item` is set and cleared when done.
    /// A modifier keeps the presenting view's body small enough for the type checker.
    func placeSearchSheet<Item, Content: View>(
        _ item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item, _ done: @escaping () -> Void) -> Content
    ) -> some View {
        sheet(isPresented: Binding(
            get: { item.wrappedValue != nil },
            set: { if !$0 { item.wrappedValue = nil } }
        )) {
            if let value = item.wrappedValue {
                content(value) { item.wrappedValue = nil }
                    #if os(macOS)
                    .frame(width: 460, height: 520)
                    #endif
            }
        }
    }
    /// For the label of a suggestion button, so its blank space takes taps too.
    func fillsSuggestionRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    /// A suggestion button that answers anywhere along its row. On iOS a list's
    /// own button style does that, margins included, where the plain style stops
    /// at the label. On the Mac that style would draw a push button.
    @ViewBuilder
    func suggestionButtonStyle() -> some View {
        #if os(macOS)
        buttonStyle(.plain)
        #else
        self
        #endif
    }
}
