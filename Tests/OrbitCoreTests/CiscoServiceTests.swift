import XCTest
@testable import OrbitCore

final class CiscoServiceTests: XCTestCase {
    private let target = "vpn.example.org"

    func testManifestChoosesVPNCore() {
        let xml = """
        <vpn rev="1.0">
          <file id="GUI" version="5.1.20.2493" />
          <file version="5.1.20.333" id="VPNCore" />
        </vpn>
        """
        XCTAssertEqual(CiscoService.version(in: Data(xml.utf8)), "5.1.20.333")
        XCTAssertNil(CiscoService.version(in: Data(xml.replacingOccurrences(of: "VPNCore", with: "Other").utf8)))
        XCTAssertNil(CiscoService.version(in: Data(xml.replacingOccurrences(of: "GUI", with: "VPNCore").utf8)))
        XCTAssertNil(CiscoService.version(in: Data(xml.replacingOccurrences(of: ".333", with: ".333beta").utf8)))
    }

    func testLoginOwnsConnectionWhileStatsStillSayDisconnected() {
        let raw = "\r  >> state: Unknown\r\n  >> state: Disconnected\r\nServer Address: Not Available"
        let idle = CiscoService.parse(raw, host: target, pending: false)
        XCTAssertEqual(idle.state, .disconnected)
        XCTAssertNil(idle.server)
        let busy = CiscoService.parse(raw, host: target, pending: true)
        XCTAssertEqual(busy.state, .connecting)
        XCTAssertTrue(busy.hasPendingLogin)
        XCTAssertFalse(CiscoService.canDisconnect(busy, expectedServer: nil))
    }

    func testSummaryOverridesInterimEventsAndIgnoresManagementTunnel() {
        let stats = """
        >> state: Disconnected
        Connection State:       Connected
        Management Connection State: Disconnected (disabled)
        Server Address:   VPN.Example.org:443
        """
        let value = CiscoService.parse(stats, host: target, pending: false)
        XCTAssertEqual(value.state, .connected)
        XCTAssertEqual(value.server, target)
        XCTAssertTrue(value.isTarget)
        XCTAssertTrue(CiscoService.canDisconnect(value, expectedServer: nil))
    }

    func testServerClassificationAndTargetCheck() {
        let other = CiscoService.parse("Connection State: Connected\nServer Address: vpn.example.org.invalid", host: target, pending: false)
        XCTAssertFalse(other.isTarget)
        XCTAssertFalse(CiscoService.canDisconnect(other, expectedServer: nil))
        XCTAssertFalse(CiscoService.canDisconnect(other, expectedServer: target))
        XCTAssertTrue(CiscoService.canDisconnect(other, expectedServer: other.server))
        let raw = "Connection State: Connected\nServer Address: 192.0.2.2:443"
        XCTAssertFalse(CiscoService.parse(raw, host: target, pending: false).isTarget)
        XCTAssertTrue(CiscoService.parse(raw, host: target, pending: false, resolvedIPs: ["192.0.2.2"]).isTarget)
        let ipv6 = "Connection State: Connected\nServer Address: [2001:db8::1]:443"
        XCTAssertTrue(CiscoService.parse(ipv6, host: target, pending: false, resolvedIPs: ["2001:db8:0::1"]).isTarget)
    }

    func testSelectedGatewayCanChangeWithoutRebuilding() {
        let address = "Connection State: Connected\nServer Address: 192.0.2.2:443"
        XCTAssertTrue(CiscoService.parse(address, host: "192.0.2.2", pending: false).isTarget)
        XCTAssertFalse(CiscoService.parse(address, host: "192.0.2.3", pending: false).isTarget)
        XCTAssertFalse(CiscoService.parse(address, host: "", pending: false).isTarget)
        let named = "Connection State: Connected\nServer Address: vpn.example.org"
        XCTAssertTrue(CiscoService.parse(named, host: "VPN.EXAMPLE.ORG", pending: false).isTarget)
        XCTAssertFalse(CiscoService.parse(named, host: "other.example.org", pending: false).isTarget)
        let idle = CiscoService.parse("Connection State: Disconnected", host: "", pending: false)
        XCTAssertFalse(idle.isTarget)
    }

    func testUnexpectedOutputNeverSuggestsAConfirmedConnection() {
        XCTAssertEqual(CiscoService.parse(">> state: Reconnecting", host: target, pending: false).state, .connecting)
        XCTAssertEqual(CiscoService.parse(">> state: Disconnecting", host: target, pending: false).state, .disconnecting)
        XCTAssertEqual(CiscoService.parse(">> error: No service", host: target, pending: false).state, .unavailable)
        let unknown = CiscoService.parse("Connection State: Connected\nServer Address: Not Available", host: target, pending: false)
        XCTAssertFalse(unknown.isTarget)
        XCTAssertFalse(CiscoService.canDisconnect(unknown, expectedServer: nil))
    }
}
