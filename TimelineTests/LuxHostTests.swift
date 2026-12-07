import Network
import XCTest
@testable import Timeline

final class LuxHostTests: XCTestCase {
    private func endpoint(_ host: String, _ port: UInt16) -> NWEndpoint {
        .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
    }

    private func found(_ name: String) -> LuxDiscoveredHost {
        LuxDiscoveredHost(
            id: name, name: name,
            endpoint: .service(name: name, type: "_lux-library._tcp", domain: "local", interface: nil),
            protocolVersion: 1
        )
    }

    private func session(_ name: String, address: String? = nil) -> LuxPairedSession {
        LuxPairedSession(
            hostName: name, sessionToken: "t", tlsFingerprint: "f", deviceId: UUID(),
            linkedLibraryIds: [], remoteAddress: address
        )
    }

    func testAnAddressWithoutAPortUsesTheCompanionPort() {
        XCTAssertEqual(LuxDiscoveredHost.at(address: " mac.example.ts.net ")?.endpoint, endpoint("mac.example.ts.net", 47_815))
        XCTAssertEqual(LuxDiscoveredHost.at(address: "100.64.0.1:5000")?.endpoint, endpoint("100.64.0.1", 5000))
        XCTAssertEqual(LuxDiscoveredHost.at(address: "fd7a::1")?.endpoint, endpoint("fd7a::1", 47_815))
        XCTAssertEqual(LuxDiscoveredHost.at(address: "[fd7a::1]:5000")?.endpoint, endpoint("fd7a::1", 5000))
    }

    func testWhatIsNotAnAddressIsRefused() {
        for typed in ["", "   ", "mac:", "mac:port", "mac:0", "mac:70000", "https://mac", "my mac", ":47815"] {
            XCTAssertNil(LuxDiscoveredHost.at(address: typed), typed)
        }
    }

    func testThePairedMacIsTriedBeforeItsAddress() {
        let hosts = LuxPhotoLink.hostsToTry(
            for: session("Lumen on Mac", address: "mac.example.ts.net"),
            discovered: [found("Lux on Mac"), found("Lumen on Mac")]
        )
        XCTAssertEqual(hosts.map(\.name), ["Lumen on Mac", "mac.example.ts.net"])
    }

    func testAwayFromHomeOnlyTheAddressIsTried() {
        let hosts = LuxPhotoLink.hostsToTry(for: session("Lumen on Mac", address: "100.64.0.1"), discovered: [])
        XCTAssertEqual(hosts.map(\.name), ["100.64.0.1"])
    }

    func testASessionSavedBeforeAddressesStillLoads() throws {
        let saved = """
        {"hostName":"Mac","sessionToken":"t","tlsFingerprint":"f",
         "deviceId":"00000000-0000-0000-0000-000000000000","linkedLibraryIds":[]}
        """
        let session = try JSONDecoder().decode(LuxPairedSession.self, from: Data(saved.utf8))
        XCTAssertNil(session.remoteAddress)
    }
}
