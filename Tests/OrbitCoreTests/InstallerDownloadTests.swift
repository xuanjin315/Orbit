import XCTest
@testable import OrbitCore

final class InstallerDownloadTests: XCTestCase {
    private let source = URL(string: "https://example.org/mac/guide")!
    private let archive = "cisco-secure-client-macos-5.1.20.123-core-vpn-webdeploy-k9.pkg.zip"

    func testInstallerRequiresUnambiguousLinks() throws {
        let direct = #"<a href="/files/\#(archive)">Mac</a>"#
        let other = #"<a href="https://files.example.org/\#(archive)">Mirror</a>"#
        let script = "<script>" + other + "</script>"
        let mac = try InstallerDownload.package(in: direct + direct + script, at: source)
        XCTAssertEqual(mac.absoluteString, "https://example.org/files/" + archive)
        let linked = try InstallerDownload.package(in: other, at: source)
        XCTAssertEqual(linked.host, "files.example.org")
        XCTAssertFalse(InstallerDownload.allowsRedirect(from: source, to: linked))
        XCTAssertThrowsError(try InstallerDownload.package(in: direct + other, at: source))
        XCTAssertThrowsError(try InstallerDownload.package(in: "<input type=password>" + direct, at: source))
        for invalid in ["Other.pkg", archive + "?token=1", archive + "#fragment",
                        archive.replacingOccurrences(of: "5.1.", with: "4.1."),
                        archive.replacingOccurrences(of: ".pkg.zip", with: ".dmg"),
                        archive.replacingOccurrences(of: "macos", with: "win")] {
            let html = direct.replacingOccurrences(of: archive, with: invalid)
            XCTAssertThrowsError(try InstallerDownload.package(in: html, at: source))
        }
    }

    func testInstallerDownloadOriginAndRedirects() {
        for address in ["http://example.org/mac", "https://user@example.org/mac", "file:///path",
                        "https://example.org:4443/mac", "https://example.org/mac#fragment", "https://localhost/mac",
                        "https://example.org/mac?token=123", "https://example.org/test%0a.pkg"] {
            let url = URL(string: address)!
            XCTAssertFalse(InstallerDownload.isValidSource(url))
            XCTAssertFalse(InstallerDownload.allowsRedirect(from: source, to: url))
        }
        XCTAssertTrue(InstallerDownload.allowsRedirect(from: source, to: URL(string: "https://EXAMPLE.org:443/new")))
        XCTAssertFalse(InstallerDownload.allowsRedirect(from: source, to: URL(string: "https://www.example.org/new")))
        XCTAssertFalse(InstallerDownload.allowsRedirect(from: source, to: URL(string: "https://example.org.example.com/")))
    }

    func testInstallerOnlyStagesSupportedFileTypes() {
        XCTAssertEqual(InstallerDownload.fileSuffix(source.appendingPathComponent(archive)), ".pkg.zip")
        XCTAssertEqual(InstallerDownload.fileSuffix(source.appendingPathComponent("client.PKG")), ".pkg")
        for file in ["client.dmg", "client.dmg.zip", "client.pkg.exe", "client.zip", "client.pkg/other",
                     "anyconnect-macos-4.10.07073-predeploy-k9.pkg"] {
            XCTAssertNil(InstallerDownload.fileSuffix(source.appendingPathComponent(file)))
        }
    }
}
