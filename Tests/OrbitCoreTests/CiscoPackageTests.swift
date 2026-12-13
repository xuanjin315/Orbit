import XCTest
@testable import OrbitCore

final class CiscoPackageTests: XCTestCase {
    private let xml = """
    <installer-gui-script>
      <license file="License.rtf"/>
      <choice><pkg-ref id="com.cisco.pkg.anyconnect.vpn"/></choice>
      <pkg-ref id="com.cisco.pkg.secureclient.gui" version="5.1.2.4">#gui_module.pkg</pkg-ref>
      <pkg-ref id="com.cisco.pkg.anyconnect.vpn" version="5.1.2.3">#vpn_module.pkg</pkg-ref>
    </installer-gui-script>
    """

    func testSingleSafeMemberOnly() throws {
        let name = "vpn-macos.pkg"
        let member = try CiscoPackage.member(in: name + "\n__MACOSX/._" + name + "\n")
        XCTAssertEqual(member, name)
        for bad in ["", "../client.pkg", "dir/client.pkg", "/tmp/client.pkg", "*.pkg", "-x.pkg", "x.pkg\nx.pkg",
                    "vpn.pkg\nsecond.pkg", "ok.pkg\nrun.sh", "abc\nvpn.pkg", "__MACOSX/._vpn.pkg", "vpn.dmg"] {
            XCTAssertThrowsError(try CiscoPackage.member(in: bad))
        }
    }

    func testExactInstallerIdentityAndNotarization() {
        let identity = "Developer ID Installer: Cisco (DE8Y96K9QP)"
        let signature = "Certificate Chain:\n    1. " + identity
        let assessment = "source=Notarized Developer ID\norigin=" + identity
        XCTAssertTrue(CiscoPackage.trusted(signature: signature, assessment: assessment))
        XCTAssertFalse(CiscoPackage.trusted(signature: signature, assessment: "origin=" + identity))
        XCTAssertFalse(CiscoPackage.trusted(signature: signature + " Test", assessment: assessment))
        XCTAssertFalse(CiscoPackage.trusted(signature: signature, assessment: assessment + " Test"))
        XCTAssertFalse(CiscoPackage.trusted(signature: "2. " + identity, assessment: assessment))
        XCTAssertFalse(CiscoPackage.trusted(signature: signature.replacingOccurrences(of: "DE8Y96K9QP", with: "EXAMPLE123"),
                                            assessment: assessment))
    }

    func testCoreVersionAndComponents() throws {
        let version = try CiscoPackage.version(in: Data(xml.utf8), expected: "5.1.2.3")
        XCTAssertEqual(version, "5.1.2.3")
        XCTAssertThrowsError(try CiscoPackage.version(in: Data(xml.utf8), expected: "5.1.3.0"))
        for (a, b) in [("5.1.2.3", "4.9.2.3"), ("#vpn_module.pkg", "https://example.org/extra.pkg"),
                       ("com.cisco.pkg.secureclient.gui", "com.example.optional"),
                       ("License.rtf", "Other.rtf"), ("com.cisco.pkg.anyconnect.vpn", "other")] {
            let changed = xml.replacingOccurrences(of: a, with: b)
            XCTAssertThrowsError(try CiscoPackage.version(in: Data(changed.utf8), expected: nil))
        }
    }

    func testTemporaryPackageIsRemoved() throws {
        let workspace = try InstallerWorkspace()
        let marker = workspace.directory.appendingPathComponent("client.pkg")
        try Data("example".utf8).write(to: marker)
        workspace.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
}
