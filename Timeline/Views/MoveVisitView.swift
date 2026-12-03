import SwiftUI
import CoreLocation

/// Re-attach one stay to a different place.
///
/// Not a rename and not a merge. Renaming relabels every other stay at that
/// place; merging folds the two places together for good. This is for the stay
/// that simply landed on the wrong neighbour, which is what coarse fixes do.
struct MoveVisitView: View {
    let visit: TimelineVisit
    let store: TimelineStore
    var onDone: () -> Void

    @State private var suggester = PlaceNameSuggester()
    @State private var query = ""
    private let addressBook = PlaceAddressBook.shared
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PlaceSearchField(
                        prompt: "Search for a place",
                        query: $query,
                        suggester: suggester,
                        focus: $searchFocused,
                        identifier: "move-visit-search",
                        onEscape: onDone
                    )
                } header: {
                    Text("Move this stay to")
                } footer: {
                    Text("Only this stay moves. Everything else at \(currentPlaceText) stays where it is.")
                        .onAppear {
                            if let currentCoordinate { addressBook.request(currentCoordinate) }
                        }
                }

                PlaceSuggestionSections(
                    suggester: suggester,
                    identifier: "move-visit-suggestion",
                    detail: address(for:),
                    onRowAppear: requestAddress(for:),
                    onChoose: move(to:)
                )
            }
            .formStyle(.grouped)
            .navigationTitle("Move Stay")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDone)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .onAppear(perform: configureSearch)
        }
        .dismissesOnEscape(onDone)
    }

    private var currentName: String {
        guard let place = store.place(for: visit.placeKey) else { return "this place" }
        return store.displayName(for: place)
    }

    private var currentCoordinate: CLLocationCoordinate2D? {
        store.place(for: visit.placeKey)?.coordinate ?? visit.coordinate
    }

    /// The place being left, with its address once that is known.
    private var currentPlaceText: String {
        guard let currentCoordinate,
              let address = suggester.mapAddress(named: currentName, near: currentCoordinate)
                ?? addressBook.address(at: currentCoordinate)
        else { return currentName }
        return "\(currentName) (\(address))"
    }

    private func address(for suggestion: PlaceNameSuggestion) -> String? {
        if let address = suggestion.address { return address }
        // A typed result and a bare address already say where they are.
        guard suggestion.source != .address, let coordinate = suggestion.coordinate else { return nil }
        return suggester.mapAddress(named: suggestion.title, near: coordinate)
            ?? addressBook.address(at: coordinate)
    }

    private func requestAddress(for suggestion: PlaceNameSuggestion) {
        guard suggestion.address == nil, suggestion.source != .address,
              let coordinate = suggestion.coordinate else { return }
        addressBook.request(coordinate)
    }

    private func configureSearch() {
        let centre = visit.coordinate
            ?? store.place(for: visit.placeKey)?.coordinate
            ?? Geo.fallbackCentre
        suggester.configure(
            around: centre,
            // The place it is wrongly attached to is not a useful suggestion.
            excludingPlaceID: visit.placeKey,
            visitedPlaces: store.visitedPlaceNameCandidates(excluding: visit.placeKey)
        )
        searchFocused = true
    }

    private func move(to suggestion: PlaceNameSuggestion) {
        Task {
            // Moving onto a place we already hold needs no lookup; a typed result
            // does, since the completer gives a name without a position.
            let resolved = suggestion.targetPlaceID == nil
                ? await suggester.coordinate(for: suggestion)
                : store.place(for: suggestion.targetPlaceID!)?.coordinate
            guard let coordinate = resolved ?? visit.coordinate else { return }
            store.moveVisit(
                visit.id,
                toPlaceNamed: suggestion.title,
                coordinate: coordinate,
                existingPlaceID: suggestion.targetPlaceID
            )
            onDone()
        }
    }
}

extension View {
    func moveVisitSheet(visit: Binding<TimelineVisit?>, store: TimelineStore) -> some View {
        placeSearchSheet(visit) { value, done in
            MoveVisitView(visit: value, store: store, onDone: done)
        }
    }
}
