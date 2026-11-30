import Foundation
import CoreLocation
import Observation

/// Street addresses for places known only by where they are.
///
/// A place you have been to is a name and a coordinate, so its address has to be
/// asked for. Apple answers one request at a time and refuses a burst of them,
/// so they queue, and an answer is kept for as long as the app runs.
@MainActor
@Observable
final class PlaceAddressBook {
    static let shared = PlaceAddressBook()

    typealias Lookup = (CLLocationCoordinate2D) async throws -> String?

    private var addresses: [String: String] = [:]
    @ObservationIgnored private var waiting: [(key: String, coordinate: CLLocationCoordinate2D)] = []
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private let lookUp: Lookup

    init(lookUp: @escaping Lookup = PlaceAddressBook.reverseGeocode) {
        self.lookUp = lookUp
    }

    /// The address there, once it has arrived.
    func address(at coordinate: CLLocationCoordinate2D) -> String? {
        addresses[Self.key(coordinate)]
    }

    func request(_ coordinate: CLLocationCoordinate2D) {
        let key = Self.key(coordinate)
        guard asked.insert(key).inserted else { return }
        waiting.append((key, coordinate))
        guard worker == nil else { return }
        worker = Task { await drain() }
    }

    /// Returns when nothing is left to look up.
    func settle() async {
        await worker?.value
    }

    private func drain() async {
        while !waiting.isEmpty {
            let next = waiting.removeFirst()
            do {
                if let address = try await lookUp(next.coordinate) {
                    addresses[next.key] = address
                }
            } catch {
                // Offline, or asked too often. Forget it was asked, so the row
                // asks again the next time it is shown.
                asked.remove(next.key)
            }
        }
        worker = nil
    }

    private static func key(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.5f,%.5f", coordinate.latitude, coordinate.longitude)
    }

    private static func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async throws -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return try await CLGeocoder().reverseGeocodeLocation(location).first?.shortAddress
    }
}

extension CLPlacemark {
    var shortAddress: String? {
        Self.shortAddress(number: subThoroughfare, street: thoroughfare, name: name, city: locality)
    }

    /// "5995 Student Union Boulevard, Vancouver". Somewhere with no street, a
    /// park say, goes by its name.
    static func shortAddress(number: String?, street: String?, name: String?, city: String?) -> String? {
        let line = street.map { [number, $0].compactMap { $0 }.joined(separator: " ") } ?? name
        let parts = [line, city].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
