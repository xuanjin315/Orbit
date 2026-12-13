import Foundation
import CryptoKit
import Darwin

public struct Profile: Codable, Equatable {
    public let organization, host, downloadPage, policyPage: String
    public var downloadURL: URL? { downloadPage.isEmpty ? nil : URL(string: downloadPage) }
    public var policyURL: URL? { policyPage.isEmpty ? nil : URL(string: policyPage) }
    public static var root: URL { FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/OrbitVPN", isDirectory: true) }
    public var key: String {
        let input = [organization, host, downloadPage, policyPage].joined(separator: "\n")
        return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public var folder: URL { Self.root.appendingPathComponent(key, isDirectory: true) }
    public enum Invalid: LocalizedError {
        case name, host, source
        public var errorDescription: String? {
            switch self {
            case .name: return "请填写机构名称，最多 100 个字符。"
            case .host: return "请输入有效的 VPN 域名或 IPv4 地址，可带端口和用户组路径。"
            case .source: return "请使用公开的 HTTPS 页面地址，不能包含账号、密码、参数或锚点。"
            }
        }
    }
    public init(organization: String, host: String, downloadPage: String = "", policyPage: String = "") throws {
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let name = trim(organization).precomposedStringWithCanonicalMapping
        guard !name.isEmpty, name.count <= 100, name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Invalid.name }
        var raw = trim(host)
        if raw.lowercased().hasPrefix("https://") { raw.removeFirst(8) }
        if raw.hasSuffix("/") { raw.removeLast() }
        guard raw.utf8.count < 512,
              raw.range(of: #"\A[A-Za-z0-9][A-Za-z0-9.-]*(?::[0-9]{1,5})?(?:/[A-Za-z0-9_~-][A-Za-z0-9._~-]*)*\z"#, options: .regularExpression) != nil,
              let parts = URLComponents(string: "https://" + raw), let gateway = parts.host?.lowercased(),
              gateway.count <= 253, (1...65535).contains(parts.port ?? 443) else { throw Invalid.host }
        let labels = gateway.components(separatedBy: ".")
        guard labels.count >= 2, labels.allSatisfy({ (1...63).contains($0.count) && !$0.hasPrefix("-") && !$0.hasSuffix("-") }) else { throw Invalid.host }
        if gateway.allSatisfy({ $0.isNumber || $0 == "." }) {
            var dest = in_addr()
            guard inet_pton(AF_INET, gateway, &dest) == 1 else { throw Invalid.host }
        }
        self.organization = name
        self.host = gateway + (parts.port.map { ":\($0)" } ?? "") + parts.path
        self.downloadPage = trim(downloadPage)
        self.policyPage = trim(policyPage)
        for page in [self.downloadPage, self.policyPage] where !page.isEmpty {
            guard page.count < 2048, let c = URLComponents(string: page), c.scheme?.lowercased() == "https",
                  let domain = c.host, domain.contains("."), c.user == nil, c.password == nil, c.query == nil,
                  c.fragment == nil, (c.port ?? 443) == 443, c.url != nil else { throw Invalid.source }
        }
    }
    public static func load() -> Profile? {
        let file = root.appendingPathComponent("Profile.plist")
        guard let data = try? Data(contentsOf: file),
              let p = try? PropertyListDecoder().decode(Profile.self, from: data) else { return nil }
        return try? Profile(organization: p.organization, host: p.host, downloadPage: p.downloadPage, policyPage: p.policyPage)
    }
    public func save() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = Self.root.appendingPathComponent("Profile.plist")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        try encoder.encode(self).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
