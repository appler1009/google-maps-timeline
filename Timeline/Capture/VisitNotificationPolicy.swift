import Foundation
import CoreLocation
import UserNotifications

/// Whether a finished stay is worth interrupting someone for.
///
/// The failure mode this guards against is not missing a notification, it is
/// sending three too many and having the user turn them off for good. Home and
/// work must never produce one.
enum VisitNotificationPolicy {
    static let minimumDuration: TimeInterval = 10 * 60
    static let worstUsableAccuracy: CLLocationAccuracy = 250
    static let dailyCap = 3
    static let quietFrom = 22
    static let quietUntil = 7

    enum Decision: Equatable {
        case notify
        /// Recorded silently — the place is already named, or not worth asking about.
        case silent(String)
        /// Worth asking about, but not right now. Held for the morning summary.
        case hold(String)
    }

    struct Context {
        var stop: CapturedStop
        var match: PlaceClusterer.Match
        /// The place already carries a name the user chose or Google supplied.
        var isNamed: Bool
        var sentToday: Int
        var now: Date
        var calendar: Calendar = .current

        init(
            stop: CapturedStop,
            match: PlaceClusterer.Match,
            isNamed: Bool,
            sentToday: Int,
            now: Date,
            calendar: Calendar = .current
        ) {
            self.stop = stop
            self.match = match
            self.isNamed = isNamed
            self.sentToday = sentToday
            self.now = now
            self.calendar = calendar
        }
    }

    static func decide(_ context: Context) -> Decision {
        guard context.stop.isClosed else { return .silent("stay still open") }
        guard context.stop.duration >= minimumDuration else { return .silent("stay too short") }
        guard context.isNamed == false else { return .silent("place already named") }
        let accuracy = context.stop.horizontalAccuracy
        guard !accuracy.isFinite || accuracy <= worstUsableAccuracy else {
            return .silent("fix too coarse to guess a place")
        }
        guard context.sentToday < dailyCap else { return .hold("daily cap reached") }
        guard !isQuiet(context.now, calendar: context.calendar) else { return .hold("quiet hours") }
        return .notify
    }

    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= quietFrom || hour < quietUntil
    }

    /// "Stayed 47 minutes near Commercial Drive" reads as a record of something
    /// that happened; a present-tense "you're at…" would be a lie, because a
    /// CLVisit departure lands several minutes late.
    static func durationPhrase(_ duration: TimeInterval) -> String {
        // Clamp first: a stay that rounds down to zero still reads as one minute,
        // and the plural has to agree with the number actually shown.
        let minutes = max(Int((duration / 60).rounded()), 1)
        if minutes < 60 { return "\(minutes) minute\(minutes == 1 ? "" : "s")" }
        let hours = minutes / 60
        let rest = minutes % 60
        if rest == 0 { return "\(hours) hour\(hours == 1 ? "" : "s")" }
        return "\(hours)h \(rest)m"
    }

    static func timeRange(_ stop: CapturedStop, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = .current
        formatter.dateFormat = nil
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        guard let end = stop.end else { return formatter.string(from: stop.start) }
        return "\(formatter.string(from: stop.start))–\(formatter.string(from: end))"
    }
}

/// The stay a notification is asking about, carried in the payload so the
/// add-stay sheet can open before the library has finished loading.
struct RecordedStaySeed: Identifiable, Equatable {
    var visitID: String
    var placeKey: String
    var coordinate: CLLocationCoordinate2D
    var start: Date
    var end: Date

    var id: String { visitID }

    static func == (lhs: RecordedStaySeed, rhs: RecordedStaySeed) -> Bool {
        lhs.visitID == rhs.visitID
            && lhs.placeKey == rhs.placeKey
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.start == rhs.start
            && lhs.end == rhs.end
    }
}

/// What a tap on a visit notification should do. Guess actions name the place
/// in place. A regular tap, and "Something else", open the add-stay sheet on
/// the stay that was recorded. Dismissing does neither.
struct VisitNotificationDecision: Equatable {
    var placeKey: String
    var name: String?
    var mergeInto: String?
    var recordedStay: RecordedStaySeed?
    var opensAddVisit: Bool
}

enum VisitNotificationPayload {
    static let placeKey = "placeKey"
    static let titles = "titles"
    static let targets = "targets"
    static let visitID = "visitID"
    static let start = "start"
    static let end = "end"
    static let latitude = "lat"
    static let longitude = "lon"
    static let guessPrefix = "guess."

    static func recordedStay(from info: [AnyHashable: Any]) -> RecordedStaySeed? {
        guard let placeKey = info[Self.placeKey] as? String, !placeKey.isEmpty,
              let visitID = info[Self.visitID] as? String, !visitID.isEmpty,
              let start = number(info[Self.start]),
              let end = number(info[Self.end]),
              let latitude = number(info[Self.latitude]),
              let longitude = number(info[Self.longitude]),
              end > start else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        return RecordedStaySeed(
            visitID: visitID,
            placeKey: placeKey,
            coordinate: coordinate,
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end)
        )
    }

    static func decision(action: String, info: [AnyHashable: Any]) -> VisitNotificationDecision? {
        guard let placeKey = info[Self.placeKey] as? String, !placeKey.isEmpty else { return nil }
        if action == UNNotificationDismissActionIdentifier { return nil }
        if action.hasPrefix(guessPrefix),
           let index = Int(action.dropFirst(guessPrefix.count)) {
            let titles = info[Self.titles] as? [String] ?? []
            let targets = info[Self.targets] as? [String] ?? []
            guard index >= 0, index < titles.count else {
                return VisitNotificationDecision(
                    placeKey: placeKey,
                    name: nil,
                    mergeInto: nil,
                    recordedStay: recordedStay(from: info),
                    opensAddVisit: true
                )
            }
            let target = index < targets.count && !targets[index].isEmpty ? targets[index] : nil
            return VisitNotificationDecision(
                placeKey: placeKey,
                name: titles[index],
                mergeInto: target,
                recordedStay: nil,
                opensAddVisit: false
            )
        }
        return VisitNotificationDecision(
            placeKey: placeKey,
            name: nil,
            mergeInto: nil,
            recordedStay: recordedStay(from: info),
            opensAddVisit: true
        )
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }
}
