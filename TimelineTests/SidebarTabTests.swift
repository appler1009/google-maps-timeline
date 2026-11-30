import XCTest
import CoreLocation
@testable import Timeline

/// Working through the days stays on the Dates tab. Places is somewhere you go
/// on purpose.
@MainActor
final class SidebarTabTests: XCTestCase {
    private let calendar = Calendar.current
    private var url: URL!
    private var database: TimelineDatabase!

    override func setUp() async throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sidebar-tabs-\(UUID().uuidString).sqlite")
        database = TimelineDatabase(fileURL: url)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: url)
    }

    private func at(year: Int = 2026, day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: 9, day: day, hour: hour))!
    }

    private func stay(_ id: String, place: String, start: Date, latitude: Double = 49.26) -> TimelineVisit {
        TimelineVisit(
            id: id,
            start: start,
            end: start.addingTimeInterval(3_600),
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: -123.11),
            semanticType: nil,
            placeKey: place
        )
    }

    /// An older day with two places, a newer day with one, and a day last year.
    private func loadedStore() async throws -> TimelineStore {
        let visits = [
            stay("school", place: "school", start: at(day: 10, hour: 9)),
            stay("annex", place: "annex", start: at(day: 10, hour: 12), latitude: 49.27),
            stay("home", place: "home", start: at(day: 12, hour: 9), latitude: 49.28),
            stay("old", place: "cabin", start: at(year: 2025, day: 3, hour: 9), latitude: 49.30),
        ]
        try await database.record(batch: TimelineBatch(visits: visits, activities: [], paths: []))
        let store = TimelineStore(database: database)
        await store.reloadFromLibrary(now: at(day: 13, hour: 8))
        return store
    }

    private func day(_ date: Date, in store: TimelineStore) throws -> DayRecord {
        try XCTUnwrap(store.day(for: calendar.startOfDay(for: date)))
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), "timed out")
    }

    func testTappingAStayShowsItWithoutLeavingTheDay() async throws {
        let store = try await loadedStore()
        let tenth = try day(at(day: 10, hour: 0), in: store)
        store.select(day: tenth)
        let run = try XCTUnwrap(PlaceVisitRun.coalesced(from: tenth.visits).last)

        store.toggleFocus(on: run)
        XCTAssertEqual(store.tab, .dates)
        XCTAssertEqual(store.selectedDayID, tenth.day)
        XCTAssertEqual(store.selectedVisitID, "annex")
        XCTAssertEqual(store.focusRegion.center.latitude, 49.27, accuracy: 0.0001)
        XCTAssertNil(store.selectedPlaceID)

        store.toggleFocus(on: run)
        XCTAssertNil(store.selectedVisitID)
        XCTAssertEqual(store.focusRegion.center.latitude, tenth.region.center.latitude, accuracy: 0.0001)
    }

    func testShowInPlacesClearsASearchThatWouldHideThePlace() async throws {
        let store = try await loadedStore()
        store.search = "nothing like it"

        store.showInPlaces(placeID: "annex")

        XCTAssertEqual(store.tab, .places)
        XCTAssertEqual(store.selectedPlaceID, "annex")
        XCTAssertEqual(store.search, "")
        XCTAssertTrue(store.takeListReveal(.places))
        XCTAssertFalse(store.takeListReveal(.places), "a list is asked to scroll once")
    }

    func testOpeningADayFromAPlaceWidensTheFiltersToHoldIt() async throws {
        let store = try await loadedStore()
        store.filterYear = 2026
        store.clampDateFilters()
        store.showInPlaces(placeID: "cabin")

        store.showInDates(at(year: 2025, day: 3, hour: 9))

        XCTAssertEqual(store.tab, .dates)
        XCTAssertEqual(store.filterYear, 2025)
        XCTAssertEqual(store.selectedDayID, calendar.startOfDay(for: at(year: 2025, day: 3, hour: 0)))
        XCTAssertTrue(store.filteredDays.contains { $0.day == store.selectedDayID })
        XCTAssertTrue(store.takeListReveal(.dates))
    }

    func testSwitchingTabsKeepsTheSearch() async throws {
        let store = try await loadedStore()
        store.selectTab(.places)
        store.search = "cab"
        store.selectTab(.dates)
        store.selectTab(.places)
        XCTAssertEqual(store.search, "cab")
    }

    func testComingBackToATabDropsTheStayPickedOut() async throws {
        let store = try await loadedStore()
        let tenth = try day(at(day: 10, hour: 0), in: store)
        store.select(day: tenth)
        store.toggleFocus(on: try XCTUnwrap(PlaceVisitRun.coalesced(from: tenth.visits).last))

        store.selectTab(.places)
        store.selectTab(.dates)

        XCTAssertNil(store.selectedVisitID)
        XCTAssertEqual(store.selectedDayID, tenth.day)
    }

    func testADayChangingUnderThePlacesTabLeavesItsMapAlone() async throws {
        let store = try await loadedStore()
        store.showInPlaces(placeID: "cabin")
        let camera = store.focusGeneration
        let reveal = store.mapRevealGeneration

        store.handleDaySelectionChange()

        XCTAssertEqual(store.focusGeneration, camera)
        XCTAssertEqual(store.mapRevealGeneration, reveal)
        XCTAssertEqual(store.tab, .places)
    }

    func testMergingFromADayStaysOnThatDay() async throws {
        let store = try await loadedStore()
        let tenth = try day(at(day: 10, hour: 0), in: store)
        store.select(day: tenth)
        store.filterYear = 2026
        store.clampDateFilters()

        store.mergePlace(from: "annex", into: "school")
        try await waitFor { store.place(for: "annex") == nil && !store.isLoading }

        XCTAssertEqual(store.tab, .dates)
        XCTAssertEqual(store.selectedDayID, tenth.day)
        XCTAssertEqual(store.filterYear, 2026)
    }

    func testThePlaceOnShowFollowsItsMerge() async throws {
        let store = try await loadedStore()
        store.showInPlaces(placeID: "annex")

        store.mergePlace(from: "annex", into: "school")
        try await waitFor { store.place(for: "annex") == nil && !store.isLoading }

        XCTAssertEqual(store.tab, .places)
        XCTAssertEqual(store.selectedPlaceID, "school")
    }
}
