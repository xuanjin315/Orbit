import Foundation
import XCTest
@testable import OrbitCore
final class LoginProtocolTests: XCTestCase {
    func testSplitPromptsAndMFA() {
        var parser = LoginProtocol()
        parser.append(">> state: Disconnected\r\nUsername: [exa")
        XCTAssertNil(parser.next())
        parser.append("mple] ")
        XCTAssertEqual(parser.next(), .username("example"))
        parser.append("\r\nPassword: ")
        XCTAssertEqual(parser.next(), .password)
        parser.append("Second Password:")
        XCTAssertEqual(parser.next(), .secondPassword)
        parser.append("  >> notice: Please respond to banner.\r\nA new line\n    is allowed.\r\naccept? [y")
        XCTAssertNil(parser.next())
        parser.append("/n]: ")
        XCTAssertEqual(parser.next(), .banner("A new line\n    is allowed."))
        parser.append(">> state: Connected\n")
        XCTAssertEqual(parser.next(), .connected)
        XCTAssertNil(parser.next())
    }
    func testNeverAcceptCertificateOrUnknownPrompt() {
        for text in ["Connect Anyway? [y/n]:", "accept? [y/n]:", ">> error: unknown", "Cisco Secure Client cannot verify server: vpn.example.org"] {
            var parser = LoginProtocol()
            parser.append(text)
            guard case .failed = parser.next() else { XCTFail("Expected refusal"); return }
        }
    }
    func testConsentIsWholeTextOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let consent = ConsentStore(folder: folder)
        let text = "Read the full text (including rules)."
        XCTAssertFalse(consent.canConfirm(text))
        try consent.approve(text)
        XCTAssertTrue(consent.canConfirm(text.replacingOccurrences(of: " ", with: "\n ")))
        XCTAssertFalse(consent.canConfirm(text + " Extra."))
        XCTAssertFalse(consent.canConfirm(text.lowercased()))
        try consent.record(.review)
        XCTAssertFalse(consent.canConfirm(text))
    }
}
