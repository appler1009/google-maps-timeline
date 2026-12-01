import XCTest
import CoreLocation
@testable import Timeline

final class TimelineParserTests: XCTestCase {
    func testParsesReferenceEiffelTowerVisit() throws {
        let parsed = try TimelineParser.parse(data: Self.fixtureJSON, sourceName: "eiffel-tower-day.json")
        XCTAssertEqual(parsed.days.count, 1)
        let day = try XCTUnwrap(parsed.days.first)
        XCTAssertEqual(day.visits.count, 2)

        let home = try XCTUnwrap(day.visits.first)
        XCTAssertEqual(home.semanticType, "Home")
        let coordinate = try XCTUnwrap(home.coordinate)
        XCTAssertEqual(coordinate.latitude, Landmark.eiffelTower.latitude, accuracy: 0.000001)
        XCTAssertEqual(coordinate.longitude, Landmark.eiffelTower.longitude, accuracy: 0.000001)

        let work = try XCTUnwrap(day.visits.last)
        XCTAssertEqual(work.semanticType, "Work")
        let workCoordinate = try XCTUnwrap(work.coordinate)
        XCTAssertEqual(workCoordinate.latitude, Landmark.louvrePyramid.latitude, accuracy: 0.000001)
        XCTAssertEqual(workCoordinate.longitude, Landmark.louvrePyramid.longitude, accuracy: 0.000001)
    }

    func testPlacesKeepReferenceCoordinates() throws {
        let parsed = try TimelineParser.parse(data: Self.fixtureJSON, sourceName: "fixture")
        let home = try XCTUnwrap(parsed.places.first { $0.semanticType == "Home" })
        let coordinate = try XCTUnwrap(home.coordinate)
        XCTAssertEqual(coordinate.latitude, Landmark.eiffelTower.latitude, accuracy: 0.000001)
        XCTAssertEqual(coordinate.longitude, Landmark.eiffelTower.longitude, accuracy: 0.000001)
    }

    /// A trip the phone caught too few fixes of has no distance of its own. The
    /// day still moved: the stays on either side say how far.
    func testGapBetweenStaysCountsWhenTheTripHasNoDistance() {
        let calendar = Calendar.current
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: hour, minute: minute))!
        }
        let a = TimelineVisit(id: "a", start: at(9), end: at(10), coordinate: .init(latitude: 49.27, longitude: -123.25), semanticType: nil, placeKey: "a")
        let b = TimelineVisit(id: "b", start: at(11), end: at(12), coordinate: .init(latitude: 49.28, longitude: -123.25), semanticType: nil, placeKey: "b")
        let bare = TimelineActivity(id: "t", start: at(10, 5), end: at(10, 50), distance: 0, startCoordinate: nil, endCoordinate: nil, kind: .automobile)
        let legs = TimelineParser.unmeasuredLegs(visits: [a, b], activities: [bare])
        XCTAssertEqual(legs.count, 1)
        XCTAssertEqual(legs[0].meters, 1112, accuracy: 20)

        let measured = TimelineActivity(id: "m", start: at(10, 5), end: at(10, 50), distance: 1500, startCoordinate: nil, endCoordinate: nil, kind: .automobile)
        XCTAssertTrue(TimelineParser.unmeasuredLegs(visits: [a, b], activities: [measured]).isEmpty)
    }

    /// A night at home that starts one evening and ends the next afternoon is one
    /// stay. Each day shows the part of it that fell on that day.
    func testAStayThatRunsPastMidnightShowsOnBothDays() throws {
        let calendar = Calendar.current
        let arrived = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 18, minute: 45)))
        let left = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 27, hour: 16, minute: 15)))
        let visit = TimelineVisit(
            id: "home-overnight",
            start: arrived,
            end: left,
            coordinate: CLLocationCoordinate2D(latitude: 49.27, longitude: -123.07),
            semanticType: "Home",
            placeKey: "home"
        )
        let parsed = TimelineParser.assemble(
            TimelineBatch(visits: [visit], activities: [], paths: []),
            sourceName: "test",
            now: left
        )
        let saturday = calendar.startOfDay(for: arrived)
        let sunday = calendar.startOfDay(for: left)
        let onSaturday = try XCTUnwrap(parsed.days.first { $0.day == saturday }?.visits.first { $0.id == visit.id })
        let onSunday = try XCTUnwrap(parsed.days.first { $0.day == sunday }?.visits.first { $0.id == visit.id })
        XCTAssertEqual(onSaturday.start, arrived)
        XCTAssertEqual(onSaturday.end, sunday)
        XCTAssertEqual(onSunday.start, sunday)
        XCTAssertEqual(onSunday.end, left)
    }

    func testRejectsUnrecognizedJSON() {
        XCTAssertThrowsError(try TimelineParser.parse(data: Data("{\"foo\":1}".utf8), sourceName: "x")) { error in
            guard case TimelineParseError.unrecognized = error else {
                return XCTFail("expected unrecognized, got \(error)")
            }
        }
    }

    func testLegacyE7Coordinates() throws {
        let json = """
        {"timelineObjects":[{"placeVisit":{
          "location":{"latitudeE7":488583700,"longitudeE7":22944810,"placeId":"eiffel","name":"Home"},
          "duration":{"startTimestamp":"2024-06-15T10:00:00Z","endTimestamp":"2024-06-15T12:00:00Z"}
        }}]}
        """
        let parsed = try TimelineParser.parse(data: Data(json.utf8), sourceName: "legacy")
        let coordinate = try XCTUnwrap(parsed.days.first?.visits.first?.coordinate)
        XCTAssertEqual(coordinate.latitude, Landmark.eiffelTower.latitude, accuracy: 0.0001)
        XCTAssertEqual(coordinate.longitude, Landmark.eiffelTower.longitude, accuracy: 0.0001)
    }

    func testBundledFixtureMatchesLandmarks() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "eiffel-tower-day", withExtension: "json"))
        let parsed = try TimelineParser.parse(data: Data(contentsOf: url), sourceName: url.lastPathComponent)
        let coordinate = try XCTUnwrap(parsed.days.first?.visits.first?.coordinate)
        XCTAssertEqual(coordinate.latitude, Landmark.eiffelTower.latitude, accuracy: 0.000001)
        XCTAssertEqual(coordinate.longitude, Landmark.eiffelTower.longitude, accuracy: 0.000001)
    }

    private static let fixtureJSON = Data(
        """
        {"semanticSegments":[
          {"startTime":"2024-06-15T10:00:00.000+02:00","endTime":"2024-06-15T12:00:00.000+02:00",
           "visit":{"topCandidate":{"placeID":"eiffel-tower","semanticType":"Home",
             "placeLocation":"\(Landmark.eiffelTowerGeoURI)"}}},
          {"startTime":"2024-06-15T12:00:00.000+02:00","endTime":"2024-06-15T12:20:00.000+02:00",
           "activity":{"start":"\(Landmark.eiffelTowerGeoURI)","end":"\(Landmark.louvrePyramidGeoURI)",
             "distanceMeters":3200,"topCandidate":{"type":"IN_PASSENGER_VEHICLE"}}},
          {"startTime":"2024-06-15T12:20:00.000+02:00","endTime":"2024-06-15T14:00:00.000+02:00",
           "visit":{"topCandidate":{"placeID":"louvre-pyramid","semanticType":"Work",
             "placeLocation":"\(Landmark.louvrePyramidGeoURI)"}}}
        ]}
        """.utf8
    )
}
