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
                    TextField("Search for a place", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .accessibilityIdentifier("move-visit-search")
                        .onKeyPress(.escape) {
                            onDone()
                            return .handled
                        }
                        .onChange(of: query) { _, value in
                            suggester.updateQuery(value)
                        }
                } header: {
                    Text("Move this stay to")
                } footer: {
                    Text("Only this stay moves. Everything else at \(currentPlaceText) stays where it is.")
                        .onAppear {
                            if let currentCoordinate { addressBook.request(currentCoordinate) }
                        }
                }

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
                                move(to: suggestion)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.title).foregroundStyle(Palette.parchment)
                                    if let address = address(for: suggestion) {
                                        Text(address).font(.caption).foregroundStyle(Palette.muted)
                                    }
                                    if let subtitle = suggestion.subtitle, !subtitle.isEmpty {
                                        Text(subtitle).font(.caption).foregroundStyle(Palette.muted)
                                    }
                                }
                                .fillsSuggestionRow()
                            }
                            .suggestionButtonStyle()
                            .accessibilityIdentifier("move-visit-suggestion")
                            .onAppear { requestAddress(for: suggestion) }
                        }
                    }
                }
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
            ?? CLLocationCoordinate2D(latitude: 49.25, longitude: -123.12)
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
    /// A modifier rather than an inline sheet, to keep SelectionCard's body inside
    /// what the type checker will take in one piece.
    func moveVisitSheet(visit: Binding<TimelineVisit?>, store: TimelineStore) -> some View {
        sheet(isPresented: Binding(
            get: { visit.wrappedValue != nil },
            set: { if !$0 { visit.wrappedValue = nil } }
        )) {
            if let value = visit.wrappedValue {
                MoveVisitView(visit: value, store: store) { visit.wrappedValue = nil }
                    #if os(macOS)
                    .frame(width: 460, height: 520)
                    #endif
            }
        }
    }
}
