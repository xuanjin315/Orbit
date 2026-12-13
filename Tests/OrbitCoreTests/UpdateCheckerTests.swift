import XCTest
@testable import OrbitCore

final class UpdateCheckerTests: XCTestCase {
    private let pageURL = URL(string: "https://example.org/guide")!
    private let termsURL = URL(string: "https://example.org/terms")!

    func testOrganizationOnlyTrustsUniqueOfficialPackage() {
        let package = "cisco-secure-client-macos-5.1.19.2-core-vpn-webdeploy-k9.pkg.zip"
        let relative = #"<a href="/files/\#(package)">Mac</a>"#
        let other = #"<a href="https://files.example.org/files/\#(package)?v=2">Mac</a>"#
        let fake = #"<a href="http://example.org/\#(package)">Mac</a>"#
        let script = "<script>" + other.replacingOccurrences(of: "5.1.19.2", with: "5.2.1.4") + "</script>"
        XCTAssertEqual(UpdateChecker.organizationVersion(in: relative + other + script, url: pageURL), "5.1.19.2")
        XCTAssertNil(UpdateChecker.organizationVersion(in: fake, url: pageURL))
        XCTAssertNil(UpdateChecker.organizationVersion(in: relative + other.replacingOccurrences(of: "5.1.19.2", with: "5.2.1.4"), url: pageURL))
        XCTAssertEqual(UpdateChecker.packageVersion(URL(string: "https://example.org/cisco-secure-client-macos-5.1.8.1-predeploy-k9.dmg")!), "5.1.8.1")
        XCTAssertEqual(UpdateChecker.packageVersion(URL(string: "https://example.org/anyconnect-macos-4.10.07073-predeploy-k9.dmg")!), "4.10.07073")
        XCTAssertNil(UpdateChecker.packageVersion(URL(string: "https://example.org/other-macos-5.1.8.1-predeploy-k9.dmg")!))
        XCTAssertNil(UpdateChecker.packageVersion(URL(string: "https://example.org/cisco-secure-client-macos-5.1.8.1-predeploy-k9.dmg.exe")!))
    }

    func testCiscoRecommendationNotLargestNumberOnPage() {
        let html = """
        <h2>5.1.99.1 Preview</h2>
        <p>Cisco recommends Cisco Secure Client <b>5.1.12.9</b> as the primary
        recommended release for all users.</p>
        """
        XCTAssertEqual(UpdateChecker.ciscoVersion(in: html), "5.1.12.9")
        XCTAssertNil(UpdateChecker.ciscoVersion(in: "<p>AnyConnect 5.1.11.8</p>"))
        XCTAssertNil(UpdateChecker.ciscoVersion(in: html.replacingOccurrences(of: "5.1.12.9", with: "5.1.12.9-beta")))
    }

    func testNumericVersionComparisonAndMissingLocalVersion() {
        let source = UpdateChecker.ciscoURL
        let compare: (String?) -> UpdateFinding = { UpdateChecker.compare("5.1.10.2", with: $0, url: source) }
        XCTAssertEqual(compare("5.1.9.9999").state, .available)
        XCTAssertEqual(compare("5.1.10.2").state, .current)
        XCTAssertEqual(compare("5.1.10.300").state, .current)
        XCTAssertEqual(compare(nil).state, .unknown)
        XCTAssertEqual(compare("not a version").state, .unknown)
    }

    func testPageDigestIgnoresNavigationScriptsAndTracking() {
        let html = """
        <main>
          <h1>Terms and conditions</h1>
          <nav>Home</nav><script>new Date()</script>
          <p>Consult current service policies and guidelines and check revised versions below.</p>
          <a href="/policies/a?utm_id=1">Network services</a>
          <a href="/policies/b">IT resources</a>
          <footer>Year 2026</footer>
        </main>
        """
        let (initial, value) = UpdateChecker.policyFinding(in: html, url: termsURL, previous: nil)
        let digest = value ?? ""
        XCTAssertEqual(initial.state, .baseline)
        XCTAssertEqual(digest.count, 64)
        let noise = html.replacingOccurrences(of: "Home", with: "Start")
            .replacingOccurrences(of: "new Date()", with: "1234")
            .replacingOccurrences(of: "2026", with: "2027")
            .replacingOccurrences(of: "utm_id=1", with: "utm_id=2")
            .replacingOccurrences(of: "and check", with: "and\n   check")
        XCTAssertEqual(UpdateChecker.policyFinding(in: noise, url: termsURL, previous: digest).0.state, .current)
        for change in [html.replacingOccurrences(of: "IT resources", with: "Revised IT resources"),
                       html.replacingOccurrences(of: "/policies/b", with: "/policies/c")] {
            XCTAssertEqual(UpdateChecker.policyFinding(in: change, url: termsURL, previous: digest).0.state, .changed)
        }
        let (error, next) = UpdateChecker.policyFinding(in: "<main><h1>Access denied</h1></main>", url: termsURL, previous: digest)
        XCTAssertEqual(error.state, .unavailable)
        XCTAssertNil(next)
    }

    func testGenericPolicyPagesAndAccessErrors() {
        for tag in ["main", "article", "body"] {
            let page = "<\(tag)><p>使用者请妥善保管个人账号和设备，防止未经授权的网络访问。</p></\(tag)>"
            XCTAssertEqual(UpdateChecker.policyFinding(in: page, url: termsURL, previous: nil).0.state, .baseline)
        }
        for title in ["403 Forbidden", "Access denied", "Sign in", "权限不足", "Just a moment"] {
            let rejected = "<title>\(title)</title><body>Users must register and follow all requirements.</body>"
            XCTAssertNil(UpdateChecker.policyDigest(in: rejected, url: termsURL))
        }
        XCTAssertNil(UpdateChecker.policyDigest(in: "<body><input type=password>Access requires your account and password.</body>", url: termsURL))
    }

    func testRedirectsRequireAnOfficialHTTPSDestination() {
        let source = UpdateChecker.Source(url: termsURL)
        XCTAssertTrue(source.allows(termsURL))
        XCTAssertTrue(source.allows(URL(string: "https://www.example.org/policies/new")))
        XCTAssertTrue(UpdateChecker.Source(url: URL(string: "https://www.example.org/")!).allows(termsURL))
        for address in ["http://example.org/policies", "https://example.org:8000/policies",
                        "https://example.org.example.com/policies", "https://user@example.org/policies",
                        "https://other.example.org/login", "https://www.www.example.org/policies"] {
            XCTAssertFalse(source.allows(URL(string: address)))
        }
        XCTAssertFalse(source.allows(UpdateChecker.ciscoURL))
    }
}
