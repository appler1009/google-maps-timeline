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
                    PlaceSearchField(
                        prompt: "Search for a place",
                        query: $query,
                        suggester: suggester,
                        focus: $searchFocused,
                        identifier: "add-visit-search",
                        onEscape: onDone
                    )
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
                        DatePicker("Arrived", selection: arrived, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("add-visit-start")
                        DatePicker("Left", selection: $end, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("add-visit-end")
                        Button("Rest of the day") { end = endOfDay(of: start) }
                            .disabled(end == endOfDay(of: start))
                            .accessibilityIdentifier("add-visit-rest-of-day")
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

    private var suggestionList: some View {
        PlaceSuggestionSections(suggester: suggester, identifier: "add-visit-suggestion", onChoose: choose)
    }

    private var timesAreInOrder: Bool { end >= start }

    /// Arrived, as the person edits it. Moving it past Left carries Left along,
    /// keeping the stay as long as it was, instead of leaving the two out of order.
    /// Only this binding does it: the timing guess sets both ends itself.
    private var arrived: Binding<Date> {
        Binding(
            get: { start },
            set: { newStart in
                let length = max(end.timeIntervalSince(start), 60)
                start = newStart
                if end < newStart { end = newStart.addingTimeInterval(length) }
            }
        )
    }

    /// 11:59 PM on the day `date` falls in: the stay lasts until the day is over
    /// and stays on that day alone, so it cannot overlap the next day's own stay.
    private func endOfDay(of date: Date) -> Date {
        let calendar = Calendar.current
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        return nextMidnight.addingTimeInterval(-60)
    }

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
            ?? Geo.fallbackCentre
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
    func addVisitSheet(day: Binding<Date?>, store: TimelineStore) -> some View {
        placeSearchSheet(day) { value, done in
            AddVisitView(day: value, store: store, onDone: done)
        }
    }
}
