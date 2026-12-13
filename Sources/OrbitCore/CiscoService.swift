import Darwin
import Foundation

public enum CiscoState: Equatable, Sendable {
    case disconnected, connecting, connected, disconnecting, unavailable
}

public struct CiscoStatus: Equatable, Sendable {
    public let state: CiscoState
    public let server: String?
    public let isTarget: Bool
    public let hasPendingLogin: Bool
    public let message: String?

    public init(state: CiscoState, server: String? = nil, isTarget: Bool = false,
                hasPendingLogin: Bool = false, message: String? = nil) {
        self.state = state
        self.server = server
        self.isTarget = isTarget
        self.hasPendingLogin = hasPendingLogin
        self.message = message
    }
}

/// The installer manifest identifies the VPN core. Its version can differ from the GUI version.
public enum CiscoService {
    private static let vpn = "/opt/cisco/secureclient/bin/vpn"
    private static let manifest = "/opt/cisco/secureclient/ACManifestVPN.xml"

    // Never treat an invalid signature or an unresponsive service as a fresh installation.
    public static var clientMissing: Bool {
        [vpn, manifest].allSatisfy { path in
            var info = stat()
            return lstat(path, &info) == -1 && errno == ENOENT
        }
    }
    private static let signature = #"anchor apple generic and certificate leaf[subject.OU] = "DE8Y96K9QP" and identifier "vpn""#

    public static func installedVersion() -> String? {
        let path = URL(fileURLWithPath: manifest)
        guard let data = try? Data(contentsOf: path) else { return nil }
        return version(in: data)
    }

    static func version(in data: Data) -> String? {
        guard data.count < 1_048_576,
              let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let nodes = try? xml.nodes(forXPath: "/vpn/file[@id='VPNCore']/@version"),
              nodes.count == 1, let value = nodes.first?.stringValue,
              value.range(of: #"^[0-9]+(\.[0-9]+){3}$"#, options: .regularExpression) != nil
        else { return nil }
        return value
    }

    public static func isTrusted() async -> Bool {
        guard FileManager.default.isExecutableFile(atPath: vpn) else { return false }
        let result = await Command.run("/usr/bin/codesign", ["--verify", "--strict", "-R=\(signature)", vpn])
        return result?.code == 0
    }

    public static func status(host: String) async -> CiscoStatus {
        guard await isTrusted() else {
            return CiscoStatus(state: .unavailable, message: "未找到可验证的 Cisco VPN 客户端。")
        }
        guard let stats = await Command.run(vpn, ["stats"], seconds: 6), stats.code == 0 else {
            return CiscoStatus(state: .unavailable, message: "无法读取 Cisco VPN 服务状态，请稍后重试。")
        }
        let pending = await loginInProgress(host: host)
        let snapshot = parse(stats.output, host: host, pending: pending)
        // DNS only helps label an already connected tunnel. It never grants certificate trust.
        guard snapshot.state == .connected, let server = snapshot.server, ipBytes(server) != nil,
              let name = normalizedHost(URLComponents(string: "https://" + host)?.host ?? host), ipBytes(name) == nil, !name.hasPrefix("-"),
              let dns = await Command.run("/usr/bin/dscacheutil", ["-q", "host", "-a", "name", name], seconds: 2),
              dns.code == 0 else { return snapshot }
        let ips = dns.output.components(separatedBy: .newlines).compactMap { line -> String? in
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2, ["ip_address", "ipv6_address"].contains(String(pair[0])) else { return nil }
            return pair[1].trimmingCharacters(in: .whitespaces)
        }
        return parse(stats.output, host: host, pending: pending, resolvedIPs: ips)
    }

    /// Call only after a user requests disconnect. Fail closed if the target changed.
    public static func disconnect(host: String, expectedServer: String? = nil) async -> Bool {
        let current = await status(host: host)
        guard canDisconnect(current, expectedServer: expectedServer) else { return false }
        let result = await Command.run(vpn, ["disconnect"], seconds: 12)
        guard result?.code == 0 else { return false }
        let after = await status(host: host)
        return after.state == .disconnected || after.state == .disconnecting
    }

    static func canDisconnect(_ status: CiscoStatus, expectedServer: String?) -> Bool {
        guard status.state == .connected, !status.hasPendingLogin, let address = status.server else { return false }
        if let expectedServer = expectedServer { return expectedServer == address }
        return status.isTarget
    }

    private static func loginInProgress(host: String) async -> Bool {
        guard !host.isEmpty, host.range(of: #"^[A-Za-z0-9./:~_-]+$"#, options: .regularExpression) != nil else { return false }
        let pattern = vpn + " connect " + host.replacingOccurrences(of: ".", with: "[.]")
        guard let matches = await Command.run("/usr/bin/pgrep", ["-u", String(getuid()), "-f", "-i", "-x", pattern]),
              matches.code == 0 else { return false }
        let pids = matches.output.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }.filter { $0 > 1 }
        guard !pids.isEmpty else { return false }
        let list = pids.prefix(16).map { String($0) }.joined(separator: ",")
        guard let ps = await Command.run("/bin/ps", ["-p", list, "-o", "state="]) else { return true }
        return ps.output.split(whereSeparator: \.isWhitespace).contains { !$0.contains("Z") }
    }

    static func parse(_ stats: String, host: String, pending: Bool, resolvedIPs: [String] = []) -> CiscoStatus {
        var summary: String?
        var lastEvent: String?
        var server: String?
        for line in stats.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0].trimmingCharacters(in: .whitespaces).lowercased() {
            case "connection state": summary = value
            case ">> state": lastEvent = value
            case "server address": server = normalizedHost(value)
            default: break
            }
        }
        let state: CiscoState
        switch (summary ?? lastEvent ?? "").lowercased() {
        case "connected": state = .connected
        case "disconnected": state = pending ? .connecting : .disconnected
        case "connecting", "reconnecting", "authenticating", "preparing": state = .connecting
        case "disconnecting": state = .disconnecting
        default: state = pending ? .connecting : .unavailable
        }
        let activeServer = state == .connected || state == .disconnecting ? server : nil
        var matchesTarget = false
        if let activeServer = activeServer, let target = normalizedHost(URLComponents(string: "https://" + host)?.host ?? host) {
            if let address = ipBytes(activeServer) {
                if let targetIP = ipBytes(target) {
                    matchesTarget = address == targetIP
                } else {
                    matchesTarget = resolvedIPs.contains { ipBytes($0) == address }
                }
            } else {
                matchesTarget = activeServer == target
            }
        }
        return CiscoStatus(state: state, server: activeServer, isTarget: matchesTarget,
                           hasPendingLogin: pending,
                           message: state == .unavailable ? "Cisco 未返回有效的连接状态。" : nil)
    }

    private static func normalizedHost(_ raw: String) -> String? {
        var value = raw.lowercased()
        if value.hasPrefix("[") {
            if value.hasSuffix("]:443") { value.removeLast(4) }
            guard value.hasSuffix("]") else { return nil }
            value = String(value.dropFirst().dropLast())
            return ipBytes(value) != nil ? value : nil
        }
        if value.hasSuffix(":443") && value.filter({ $0 == ":" }).count == 1 {
            value.removeLast(4)
        }
        if value.hasSuffix(".") { value.removeLast() }
        if ipBytes(value) != nil { return value }
        guard value.count <= 253,
              value.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+$"#, options: .regularExpression) != nil
        else { return nil }
        return value
    }

    private static func ipBytes(_ text: String) -> Data? {
        var ipv4 = in_addr()
        if inet_pton(AF_INET, text, &ipv4) == 1 { return withUnsafeBytes(of: ipv4) { Data($0) } }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, text, &ipv6) == 1 { return withUnsafeBytes(of: ipv6) { Data($0) } }
        return nil
    }
}

// Run local tools directly, with no interactive input or logs.
// Drain stdout while running so a large tunnel report cannot deadlock on the pipe.
struct Command {
    let code: Int32
    let output: String

    static func run(_ path: String, _ arguments: [String], seconds: Double = 3,
                    includeErrors: Bool = false, outputFile: FileHandle? = nil) async -> Command? {
        await withCheckedContinuation { completion in
            DispatchQueue.global(qos: .utility).async {
                completion.resume(returning: capture(path, arguments, seconds, includeErrors, outputFile))
            }
        }
    }

    private static func capture(_ path: String, _ arguments: [String], _ seconds: Double,
                                _ includeErrors: Bool, _ outputFile: FileHandle?) -> Command? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.environment = ["LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                            "HOME": NSHomeDirectory()]
        let pipe = Pipe()
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return nil }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        if includeErrors { task.standardError = pipe } else { task.standardError = FileHandle.nullDevice }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        do { try task.run() } catch { return nil }
        defer {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            try? pipe.fileHandleForReading.close()
        }
        var data = Data()
        var written = 0
        var buffer = [UInt8](repeating: 0, count: outputFile == nil ? 8192 : 65536)
        while ProcessInfo.processInfo.systemUptime < deadline {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                if let file = outputFile {
                    written += count
                    guard written <= 512 * 1024 * 1024 else { return nil }
                    do { try file.write(contentsOf: Data(buffer.prefix(count))) } catch { return nil }
                } else {
                    guard data.count + count <= 1_048_576 else { return nil }
                    data.append(buffer, count: count)
                }
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                return nil
            } else if !task.isRunning {
                if count < 0 { continue }
                return Command(code: task.terminationStatus, output: String(decoding: data, as: UTF8.self))
            } else {
                usleep(outputFile == nil ? 20_000 : 500)
            }
        }
        return nil
    }
}
