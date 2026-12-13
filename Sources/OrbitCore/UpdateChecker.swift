import Foundation
import CryptoKit

public enum UpdateState: String, Codable, Sendable {
    case current, available, baseline, changed, unknown, unavailable
}

public struct UpdateFinding: Codable, Equatable, Sendable {
    public let state: UpdateState
    public let summary: String
    public let detail: String
    public let url: URL?
    public let version: String?

    public init(state: UpdateState, summary: String, detail: String, url: URL?, version: String? = nil) {
        self.state = state
        self.summary = summary
        self.detail = detail
        self.url = url
        self.version = version
    }
}

public struct UpdateReport: Codable, Equatable, Sendable {
    public let organization: UpdateFinding
    public let cisco: UpdateFinding
    public let policy: UpdateFinding
    public let policyDigest: String?
    public let checkedAt: Date

    public init(organization: UpdateFinding, cisco: UpdateFinding, policy: UpdateFinding,
                policyDigest: String?, checkedAt: Date) {
        self.organization = organization
        self.cisco = cisco
        self.policy = policy
        self.policyDigest = policyDigest
        self.checkedAt = checkedAt
    }
}

/// Checks public HTML only. The caller owns the policy baseline and decides when to save it.
/// This module never talks to the tunnel, installs a package, or accepts a login banner.
public enum UpdateChecker {
    public static let ciscoURL = URL(string: "https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html")!

    public static func check(installedVersion: String?, previousPolicyDigest: String?,
                             organizationURL: URL?, policyURL: URL?) async -> UpdateReport {
        async let organization = versionCheck(organizationURL, installed: installedVersion)
        async let cisco = versionCheck(ciscoURL, installed: installedVersion)
        async let policy = policyCheck(policyURL, previous: previousPolicyDigest)
        let (s, c, p) = await (organization, cisco, policy)
        return UpdateReport(organization: s, cisco: c, policy: p.0, policyDigest: p.1, checkedAt: Date())
    }

    private static func missing(_ name: String) -> UpdateFinding {
        UpdateFinding(state: .unknown, summary: "未设置", detail: "可在设置中填写\(name)的 HTTPS 链接。", url: nil)
    }

    static func versionCheck(_ url: URL?, installed: String?) async -> UpdateFinding {
        guard let url = url else { return missing("机构下载页") }
        let source = Source(url: url)
        guard source.allows(url) else { return invalidAddress }
        // A fixed package URL encodes a version. Never download it or treat it as a release feed.
        if let version = packageVersion(url) {
            return compare(version, with: installed, url: url)
        }
        if ["dmg", "pkg", "zip", "gz", "exe", "msi"].contains(url.pathExtension.lowercased()) {
            return source.failure("无法从文件名识别 Mac 客户端版本。请改用发布页面。")
        }
        do {
            let page = try await download(source)
            let release = url == ciscoURL ? ciscoVersion(in: page) : organizationVersion(in: page, url: url)
            guard let version = release else {
                return source.failure("没有识别到唯一的 Mac 客户端版本，请打开来源页面核对。")
            }
            return compare(version, with: installed, url: url)
        } catch {
            return source.failure(error.localizedDescription)
        }
    }

    static func policyCheck(_ url: URL?, previous: String?) async -> (UpdateFinding, String?) {
        guard let url = url else { return (missing("条款页面"), nil) }
        let source = Source(url: url)
        guard source.allows(url) else { return (invalidAddress, nil) }
        do {
            return policyFinding(in: try await download(source), url: url, previous: previous)
        } catch {
            return (source.failure(error.localizedDescription), nil)
        }
    }

    private static var invalidAddress: UpdateFinding {
        UpdateFinding(state: .unavailable, summary: "地址无效", detail: "请使用不含账号或密码的 HTTPS 网址。", url: nil)
    }

    // MARK: - Parsing

    static func packageVersion(_ url: URL) -> String? {
        guard validHTTPS(url) else { return nil }
        let filename = #"^(?:cisco[-_])?(?:secure[-_]client|anyconnect)[-_](?:macosx?|mac)[-_]([0-9]{1,5}(?:\.[0-9]{1,5}){2,3})(?:[-_](?:core[-_]vpn[-_])?(?:webdeploy|predeploy))?(?:[-_]k9)?\.(?:pkg|dmg)(?:\.zip)?$"#
        return captures(filename, in: url.lastPathComponent).first
    }

    static func organizationVersion(in page: String, url: URL) -> String? {
        // Resolve relative links and inspect filenames only. Never follow page links.
        let versions = Set(releaseLinks(in: page, url: url).compactMap(packageVersion))
        return versions.count == 1 ? versions.first : nil
    }

    static func releaseLinks(in page: String, url: URL) -> [URL] {
        let cleaned = stripNonContent(page)
        guard validHTTPS(url), !isErrorPage(cleaned) else { return [] }
        return links(in: cleaned, base: url)
    }

    static func ciscoVersion(in page: String) -> String? {
        // Do not pick arbitrary high numbers from the caveats or module tables.
        let recommendation = #"Cisco recommends Cisco Secure Client (5\.1\.[0-9]{1,5}\.[0-9]{1,5}) as the primary recommended release\b"#
        let prefix = String(page.prefix(300_000))
        let versions = Set(captures(recommendation, in: text(of: stripNonContent(prefix))))
        return versions.count == 1 ? versions.first : nil
    }

    static func compare(_ available: String, with installed: String?, url: URL) -> UpdateFinding {
        let role = url == ciscoURL ? "Cisco 5.1 推荐版" : "机构提供的 Mac 版"
        let message = packageVersion(url) != nil
            ? "链接中的版本为 \(available)。固定文件名无法跟踪后续发布。"
            : "\(role)为 \(available)。"
        guard let installed = installed,
              installed.range(of: #"\A[0-9]{1,5}(?:\.[0-9]{1,5}){2,3}\z"#, options: .regularExpression) != nil else {
            return UpdateFinding(state: .unknown, summary: "本机版本未知", detail: message + "未能读取本机 VPN 核心版本。",
                                 url: url, version: available)
        }
        let difference = installed.compare(available, options: .numeric)
        let newer = difference == .orderedAscending
        let summary = newer ? "有新版本" : difference == .orderedSame ? "版本一致" : "本机版本较新"
        let compatibility = newer ? "请先核对 macOS 兼容性与机构要求。" : ""
        return UpdateFinding(state: newer ? .available : .current, summary: summary,
                             detail: message + "本机为 \(installed)。" + compatibility, url: url, version: available)
    }

    static func policyFinding(in page: String, url: URL, previous: String?) -> (UpdateFinding, String?) {
        guard let digest = policyDigest(in: page, url: url) else {
            return (Source(url: url).failure("未能读取公开条款正文，请打开原页面核对。"), nil)
        }
        let finding: UpdateFinding
        if let saved = previous, !saved.isEmpty {
            let changed = saved != digest
            finding = UpdateFinding(state: changed ? .changed : .current,
                                    summary: changed ? "页面有变化" : "页面未变",
                                    detail: changed
                                        ? "条款页面正文或链接有变化，请到原页面核对。"
                                        : "条款页面正文和链接与上次一致。未检查链接中的其他页面。",
                                    url: url)
        } else {
            finding = UpdateFinding(state: .baseline, summary: "首次核验",
                                    detail: "已读取条款页面。下次可比较正文和链接，首次无法判断有无变更。",
                                    url: url)
        }
        return (finding, digest)
    }

    private static func links(in html: String, base: URL) -> [URL] {
        captures(#"<a\b[^>]*?\shref\s*=\s*["']([^"'<>]+)["']"#, in: html).compactMap { raw in
            let href = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.hasPrefix("#"), let link = URL(string: href, relativeTo: base)?.absoluteURL,
                  validHTTPS(link) else { return nil }
            return link
        }
    }

    // Detect common HTTP-200 error, sign-in and challenge pages. Ambiguous results must
    // never replace the caller's last successful baseline.
    private static func isErrorPage(_ html: String) -> Bool {
        if html.range(of: #"(?i)<input\b[^>]*\btype\s*=\s*["']?password\b"#, options: .regularExpression) != nil {
            return true
        }
        let titles = captures(#"<(?:title|h1|h2)\b[^>]*>(.*?)</(?:title|h1|h2)\s*>"#, in: html).prefix(4).map(text)
        let intro = String(text(of: String(html.prefix(4096))).prefix(160))
        let error = #"(?i)\b(?:40[01349]|50[0234]|access denied|not found|permission denied|authentication required|login required|server error|service unavailable|temporarily unavailable|request blocked|verify you are human|just a moment)\b|拒绝访问|访问受限|无权访问|没有权限|页面不存在|请先登录|权限不足|验证码|系统错误"#
        let login = #"(?i)^(?:sign[ -]?in|log[ -]?in|single sign[ -]?on|forbidden|unauthorized|error|登录|登陆|错误)(?:\b|\s|[，。｜·：])"#
        return (titles + [intro]).contains { title in
            title.range(of: error, options: .regularExpression) != nil ||
            title.range(of: login, options: .regularExpression) != nil
        }
    }

    static func policyDigest(in page: String, url: URL) -> String? {
        let cleaned = stripNonContent(page)
        guard validHTTPS(url), !isErrorPage(cleaned) else { return nil }
        for tag in ["main", "article", "body"] {
            let pattern = "<\(tag)\\b[^>]*>(.*?)</\(tag)\\s*>"
            guard let section = captures(pattern, in: cleaned).first else { continue }
            let body = text(of: section)
            guard body.count >= 24, !isErrorPage(section) else { return nil }
            let index = Set(links(in: section, base: url).compactMap { link -> String? in
                guard var parts = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return nil }
                parts.fragment = nil
                let query = (parts.queryItems ?? []).filter { !$0.name.lowercased().hasPrefix("utm_") }
                parts.queryItems = query.isEmpty ? nil : query
                return parts.string
            }).sorted()
            let content = ([body] + index).joined(separator: "\n")
            return SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        return nil
    }

    private static func stripNonContent(_ source: String) -> String {
        let pattern = #"(?is)<!--.*?-->|<(script|style|noscript|nav|footer|template|svg)\b[^>]*>.*?</\1\s*>"#
        return source.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
    }

    private static func text(of html: String) -> String {
        html.replacingOccurrences(of: #"<[^>]*>|&nbsp;|&#160;"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func captures(_ pattern: String, in source: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return re.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            guard let range = Range($0.range(at: 1), in: source) else { return nil }
            return String(source[range])
        }
    }

    // MARK: - Transport

    private static func validHTTPS(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return (1...65535).contains(url.port ?? 443)
    }

    struct Source: Sendable {
        let url: URL
        func allows(_ candidate: URL?) -> Bool {
            guard let candidate = candidate, validHTTPS(url), validHTTPS(candidate),
                  (candidate.port ?? 443) == (url.port ?? 443),
                  let host = candidate.host?.lowercased(), let configured = url.host?.lowercased() else { return false }
            let alternate = configured.hasPrefix("www.") ? String(configured.dropFirst(4)) : "www." + configured
            return host == configured || host == alternate
        }

        func failure(_ reason: String) -> UpdateFinding {
            UpdateFinding(state: .unavailable, summary: "无法核验", detail: reason, url: url)
        }
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        let source: Source
        init(_ source: Source) { self.source = source }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(source.allows(request.url) ? request : nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let tls = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(tls ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }
    }

    private static func download(_ source: Source) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 16
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: RedirectGuard(source), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: source.url)
        guard let http = response as? HTTPURLResponse, source.allows(http.url) else {
            throw URLError(.badServerResponse)
        }
        guard http.statusCode == 200 else {
            throw NSError(domain: "Orbit.UpdateChecker", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "来源返回 HTTP \(http.statusCode)，请打开原页面核对。"])
        }
        // Examine headers before consuming the body, even for an extensionless download URL.
        let limit = 4_000_000
        guard http.mimeType == "text/html" || http.mimeType == "application/xhtml+xml",
              http.expectedContentLength <= limit else { throw URLError(.cannotDecodeContentData) }
        var data = [UInt8]()
        data.reserveCapacity(max(0, Int(http.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let page = String(bytes: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return page
    }
}
