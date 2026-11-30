import SwiftUI
import CoreLocation
import MapKit

/// Add a stay the recorder could not have seen.
///
/// A two-minute school drop-off never becomes a `CLVisit`, but the drive around
/// it was recorded — so picking the place is usually enough, and the times can be
/// read back out of the movement. The search is the same one the rename sheet
/// uses, so the suggestions agree with what renaming would have offered.
struct AddVisitView: View {
    let day: Date
    let store: TimelineStore
    /// Set when this sheet is naming a stay the phone already recorded.
    var recordedStay: RecordedStaySeed? = nil
    var onDone: () -> Void

    @State private var suggester = PlaceNameSuggester()
    @State private var query = ""
    @State private var chosen: PlaceNameSuggestion?
    @State private var start = Date()
    @State private var end = Date()
    @State private var basis: VisitTimingGuesser.Guess.Basis?
    @State private var isGuessing = false
    /// Resolved when the place is chosen. Nil means we do not know where it is,
    /// and guessing would put the stay somewhere it never happened.
    @State private var chosenCoordinate: CLLocationCoordinate2D?
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Search for a place", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .accessibilityIdentifier("add-visit-search")
                        .onKeyPress(.escape) {
                            onDone()
                            return .handled
                        }
                        .onChange(of: query) { _, value in
                            suggester.updateQuery(value)
                        }
                } header: {
                    Text("Place")
                } footer: {
                    Text(chosen == nil ? "Pick where you stopped." : "")
                }

                if let chosen {
                    Section("Chosen") {
                        LabeledContent(chosen.title) {
                            Button("Change") {
                                self.chosen = nil
                                searchFocused = true
                            }
                        }
                    }

                    Section {
                        // Date as well as time. A time-only picker keeps both ends
                        // on the day the sheet was opened for, so a night at home
                        // that runs into the next afternoon cannot be entered.
                        // No `in: start...` either: a bounded time wheel wraps a
                        // step below the bound round to the other half of the day.
                        DatePicker("Arrived", selection: $start, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("add-visit-start")
                        DatePicker("Left", selection: $end, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("add-visit-end")
                    } header: {
                        Text("When")
                    } footer: {
                        if chosenCoordinate == nil && !isGuessing {
                            Text("Could not find where this place is. Pick another result.")
                        } else if chosenCoordinate == nil {
                            Text("Finding where this place is…")
                        } else if !timesAreInOrder {
                            Text("Left is before Arrived. Set the times in order.")
                                .foregroundStyle(Palette.copper)
                        } else if recordedStay != nil && runsPastMidnight {
                            Text("This runs past midnight, so it shows on both days.")
                        } else if recordedStay != nil {
                            Text("This stay was already recorded. Saving names it.")
                        } else if runsPastMidnight {
                            Text("This runs past midnight, so it shows on both days. \(timingExplanation)")
                        } else {
                            Text(timingExplanation)
                        }
                    }
                } else {
                    suggestionList
                }
            }
            .formStyle(.grouped)
            .navigationTitle(recordedStay == nil ? "Add a Stay" : "Name this Stay")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDone)
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(recordedStay == nil ? "Add" : "Save", action: save)
                        .disabled(chosen == nil || chosenCoordinate == nil || !timesAreInOrder)
                        .accessibilityIdentifier("add-visit-save")
                }
            }
            .onAppear(perform: configureSearch)
        }
        .dismissesOnEscape(onDone)
    }

    @ViewBuilder
    private var suggestionList: some View {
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
                        choose(suggestion)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.title).foregroundStyle(Palette.parchment)
                            if let subtitle = suggestion.subtitle, !subtitle.isEmpty {
                                Text(subtitle).font(.caption).foregroundStyle(Palette.muted)
                            }
                        }
                        .fillsSuggestionRow()
                    }
                    .suggestionButtonStyle()
                    .accessibilityIdentifier("add-visit-suggestion")
                }
            }
        }
    }

    private var timesAreInOrder: Bool { end >= start }

    private var runsPastMidnight: Bool {
        Calendar.current.startOfDay(for: end) > Calendar.current.startOfDay(for: start)
    }

    private var timingExplanation: String {
        if isGuessing { return "Reading the day's movement…" }
        switch basis {
        case .stopped:
            return "Taken from where the day's movement slows to a stop near here."
        case .droveBy:
            return "The day's movement passes here without stopping, so this is a short stay around that moment. Adjust it if you were longer."
        case .unknown, nil:
            return "Nothing recorded nearby, so this is a guess in the day's biggest gap. Set the times yourself."
        }
    }

    private func configureSearch() {
        if let recordedStay {
            start = recordedStay.start
            end = recordedStay.end
            let centre = recordedStay.coordinate
            suggester.configure(
                around: centre,
                searchingNear: [centre],
                excludingPlaceID: recordedStay.placeKey,
                visitedPlaces: store.visitedPlaceNameCandidates(excluding: recordedStay.placeKey)
            )
            searchFocused = true
            return
        }
        let centre = store.day(for: day)?.region.center
            ?? store.parsed?.places.compactMap(\.coordinate).first
            ?? CLLocationCoordinate2D(latitude: 49.25, longitude: -123.12)
        // Where the day's stops were, not only the middle of them: a day spent
        // at both ends of a city has its middle somewhere nobody went.
        let stops = (store.day(for: day)?.visits ?? []).compactMap(\.coordinate)
        suggester.configure(
            around: centre,
            searchingNear: stops.isEmpty ? [centre] : stops,
            excludingPlaceID: "",
            visitedPlaces: store.visitedPlaceNameCandidates(excluding: "")
        )
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        start = noon
        end = noon.addingTimeInterval(VisitTimingGuesser.blindDuration)
        searchFocused = true
    }

    private func choose(_ suggestion: PlaceNameSuggestion) {
        chosen = suggestion
        query = suggestion.title
        chosenCoordinate = nil
        isGuessing = true
        Task {
            // A typed result is a name and a subtitle with no position; the
            // suggester runs it through a search to find out where it is.
            guard let coordinate = await suggester.coordinate(for: suggestion) else {
                isGuessing = false
                return
            }
            chosenCoordinate = coordinate
            // The phone already knows when this stay happened. Guessing from the
            // day's movement would overwrite those times with a different window.
            if recordedStay == nil {
                let guess = await store.suggestedTiming(for: coordinate, on: day)
                start = guess.start
                end = guess.end
                basis = guess.basis
            }
            isGuessing = false
        }
    }

    private func save() {
        // Never fall back to the middle of the map: a stay placed there did not
        // happen anywhere.
        guard let chosen, let coordinate = chosenCoordinate, timesAreInOrder else { return }
        if let recordedStay {
            store.placeRecordedStay(
                visitID: recordedStay.visitID,
                name: chosen.title,
                coordinate: coordinate,
                start: start,
                end: end,
                mergingInto: chosen.targetPlaceID
            )
        } else {
            store.addVisit(
                name: chosen.title,
                coordinate: coordinate,
                start: start,
                end: end,
                mergingInto: chosen.targetPlaceID
            )
        }
        onDone()
    }
}

extension View {
    /// Kept as a modifier rather than an inline sheet: SelectionCard's body is
    /// already at the edge of what the type checker will do in one piece.
    func addVisitSheet(day: Binding<Date?>, store: TimelineStore) -> some View {
        sheet(isPresented: Binding(
            get: { day.wrappedValue != nil },
            set: { if !$0 { day.wrappedValue = nil } }
        )) {
            if let value = day.wrappedValue {
                AddVisitView(day: value, store: store) { day.wrappedValue = nil }
                    #if os(macOS)
                    .frame(width: 460, height: 520)
                    #endif
            }
        }
    }
}
