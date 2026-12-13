import Foundation
import XCTest
@testable import OrbitCore
final class ConsentStoreTests: XCTestCase {
    func testApprovalBoundToProfileAndRevocable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = ConsentStore(folder: dir)
        XCTAssertFalse(first.enabled)
        try first.approve("This is the \noriginal text.")
        XCTAssertTrue(first.enabled)
        XCTAssertEqual(first.text, "This is the original text.")
        XCTAssertFalse(ConsentStore(folder: dir.appendingPathComponent("second")).enabled)
        try first.revoke()
        XCTAssertFalse(first.enabled)
        try first.approve("This is the original text.")
        try Data("review".utf8).write(to: dir.appendingPathComponent("banner-status"))
        XCTAssertFalse(first.enabled)
        XCTAssertThrowsError(try first.approve(""))
    }
    func testProfileSeparation() throws {
        let a = try Profile(organization: "A", host: "HTTPS://VPN.Example.ORG:443/Group")
        XCTAssertEqual(a.host, "vpn.example.org:443/Group")
        let b = try Profile(organization: "B", host: a.host)
        XCTAssertFalse(a.key == b.key)
        XCTAssertThrowsError(try Profile(organization: "A", host: "vpn.test -s"))
        XCTAssertThrowsError(try Profile(organization: "A", host: "vpn.test", policyPage: "https://user@mysite.test"))
        XCTAssertThrowsError(try Profile(organization: "", host: "vpn.test"))
    }
}
