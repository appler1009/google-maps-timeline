import SwiftUI

/// Rename, set location and unmerge for one place: the entries of the place's
/// overflow menu, and of the menu on a stay at it.
struct PlaceActionItems: View {
    /// Handed in: a context menu is not sure to carry the environment.
    let store: TimelineStore
    let placeID: String
    var onRename: () -> Void
    var onSetLocation: () -> Void

    var body: some View {
        if let place = store.place(for: placeID), store.canRename(place) {
            Button("Rename place…", action: onRename)
        }
        Button(
            store.hasCorrectedLocation(placeID) ? "Change location…" : "Set location…",
            action: onSetLocation
        )
        let sources = store.sourcesMerged(into: placeID)
        if !sources.isEmpty {
            Menu("Unmerge") {
                ForEach(sources, id: \.id) { source in
                    Button(source.title) {
                        store.unmergePlace(from: source.id)
                    }
                }
            }
        }
    }
}

/// Overflow menu for a place, shared by the Places list and the map's card.
struct PlaceActionsMenu: View {
    @Environment(TimelineStore.self) private var store
    let placeID: String
    var onRename: () -> Void
    var onSetLocation: () -> Void

    var body: some View {
        Menu {
            PlaceActionItems(
                store: store,
                placeID: placeID,
                onRename: onRename,
                onSetLocation: onSetLocation
            )
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(Palette.muted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .buttonStyle(.plain)
        .accessibilityLabel("Place actions")
        .accessibilityIdentifier("place-actions-\(placeID)")
    }
}

extension View {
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
