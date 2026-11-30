import SwiftUI

/// The Places tab: a search field over every place, most visited first.
struct PlacesTabView: View {
    @Environment(TimelineStore.self) private var store
    @State private var renamingPlaceID: String?
    /// The place whose "Set location…" was chosen.
    @State private var relocatingPlaceID: String?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader { searchField }
            placesList
        }
        .placeRenameSheet(placeID: $renamingPlaceID, store: store)
        .setPlaceLocationSheet(placeID: $relocatingPlaceID, store: store)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            TextField("Find a place", text: Bindable(store).search)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onKeyPress(.escape) {
                    guard !store.search.isEmpty else { return .ignored }
                    store.search = ""
                    return .handled
                }
                .accessibilityIdentifier("place-search")
            if !store.search.isEmpty {
                Button {
                    store.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: SidebarFieldMetrics.fontSize))
        .padding(.horizontal, 10)
        .frame(height: SidebarFieldMetrics.height)
        .sidebarFieldChrome()
    }

    private var placesList: some View {
        ScrollViewReader { proxy in
            List(selection: Bindable(store).selectedPlaceID) {
                ForEach(store.filteredPlaces) { place in
                    PlaceRow(
                        place: place,
                        title: store.displayName(for: place),
                        subtitle: store.subtitle(for: place),
                        onRename: { renamingPlaceID = place.id },
                        onSetLocation: { relocatingPlaceID = place.id }
                    )
                    .tag(place.id)
                    .id(place.id)
                    .sidebarRowBackground(isSelected: store.selectedPlaceID == place.id)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        searchFocused = false
                        store.select(place: place)
                    }
                    .accessibilityIdentifier("place-\(place.id)")
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            #if os(iOS)
            .scrollDismissesKeyboard(.immediately)
            #endif
            .onAppear {
                if store.takeListReveal(.places) { scrollToSelection(proxy) }
            }
            .onChange(of: store.listReveal) { _, _ in
                if store.takeListReveal(.places) { scrollToSelection(proxy) }
            }
            .onChange(of: store.selectedPlaceID) { _, _ in
                store.handlePlaceSelectionChange()
            }
        }
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy) {
        guard let id = store.selectedPlaceID else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }
}

struct PlaceRow: View {
    let place: PlaceRecord
    let title: String
    let subtitle: String
    var onRename: () -> Void
    var onSetLocation: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let symbol = TimelineParser.symbolName(place.semanticType) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(pinColor)
                    .frame(width: 12)
            } else {
                Circle()
                    .fill(pinColor)
                    .frame(width: 8, height: 8)
                    .frame(width: 12)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.parchment)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            PlaceActionsMenu(placeID: place.id, onRename: onRename, onSetLocation: onSetLocation)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("place-\(place.id)")
        .accessibilityAddTraits(.isButton)
    }

    private var pinColor: Color {
        switch place.semanticType {
        case "Home": return Palette.copper
        case "Work": return Palette.water
        default: return Palette.parchment.opacity(0.55)
        }
    }
}
