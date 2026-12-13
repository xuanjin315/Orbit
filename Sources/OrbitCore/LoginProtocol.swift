import Foundation

/// Only Cisco output belongs in this parser. It never receives input field values.
public enum LoginEvent: Equatable {
    case username(String), password, secondPassword, group(String, String), verification
    case banner(String), browser, connected, failed(String)
}

public struct LoginProtocol {
    private var buffer = ""
    private var finished = false
    public init() {}

    // A PTY read can split a prompt at any byte. The controller coalesces bursts before taking it.
    public mutating func append(_ output: String) {
        guard !finished else { return }
        buffer += output.replacingOccurrences(of: "\r", with: "\n")
        if buffer.utf8.count > 65536 { buffer = ">> error: Output limit exceeded" }
    }
    private mutating func take(_ event: LoginEvent) -> LoginEvent {
        buffer = ""
        switch event {
        case .failed, .connected: finished = true
        default: break
        }
        return event
    }
    public mutating func next() -> LoginEvent? {
        guard !finished else { return nil }
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let folded = text.lowercased()
        let last = String(text.split(separator: "\n").last ?? "").trimmingCharacters(in: .whitespaces)
        if folded.contains("connect anyway?") || folded.contains("cannot verify server:") ||
            folded.contains("certificate is from an untrusted source") || folded.contains("untrusted vpn server") {
            return take(.failed("无法验证 VPN 服务器证书。已停止登录，请核对服务器地址并联系机构 IT。"))
        }
        if folded.contains("connect capability is unavailable") {
            return take(.failed("另一个 Cisco 窗口正在登录。请先结束原来的登录，再试一次。"))
        }
        if folded.contains(">> error:") || folded.contains("connection attempt terminated") ||
            folded.contains("connection attempt has failed") || folded.contains("login failed") ||
            folded.contains("authentication failed") {
            let reason = folded.contains("login failed") || folded.contains("authentication failed")
                ? "认证未通过，请核对账号、密码和二次验证。"
                : "Cisco 已结束本次连接。请检查网关地址、网络和认证状态。"
            return take(.failed(reason))
        }
        // Only a complete, delimited banner may be considered for automatic consent.
        if let marker = text.range(of: #"(?:^|\n)[ \t]*>>[ \t]+notice: Please respond to banner\.[ \t]*\n"#, options: .regularExpression) {
            guard let prompt = text.range(of: #"\n[ \t]*accept\? \[y/n\]:\z"#, options: .regularExpression),
                  marker.upperBound <= prompt.lowerBound else { return nil }
            let body = String(text[marker.upperBound..<prompt.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, body.utf8.count < 32768,
                  !body.contains(">>"), !body.contains("accept? [y/n]"),
                  !body.contains("\u{1B}") else { return take(.failed("无法完整识别登录条款，未发送确认。")) }
            return take(.banner(body))
        }
        if last.lowercased().contains("[y/n]") {
            return take(.failed("遇到未识别的确认请求，已停止登录。请核对机构说明。"))
        }
        let prompt = last.lowercased()
        if let match = last.range(of: #"(?i)^username\s*:\s*(?:\[[^\]\r\n]*\])?\z"#, options: .regularExpression), !match.isEmpty {
            let suggested = Self.defaultValue(last)
            return take(.username(suggested))
        }
        if prompt == "password:" { return take(.password) }
        if ["second password:", "secondary password:", "password 2:"].contains(prompt) { return take(.secondPassword) }
        if ["passcode:", "answer:", "verification code:", "response:", "otp:", "token:"].contains(prompt) {
            return take(.verification)
        }
        if prompt.hasPrefix("group:") {
            let groups = text.components(separatedBy: "\n").filter {
                $0.range(of: #"^\s*\d{1,4}[).:]\s*[^\n]{1,120}$"#, options: .regularExpression) != nil
            }.prefix(8).joined(separator: "\n")
            return take(.group(Self.defaultValue(last), groups))
        }
        if text.range(of: #"(?m)^\s*>>\s*state:\s*Connected\s*$"#,options: .regularExpression) != nil {
            return take(.connected)
        }
        if folded.contains("browser") && (folded.contains("authenticat") || folded.contains("login")) {
            return take(.browser)
        }
        return nil
    }
    private static func defaultValue(_ line: String) -> String {
        guard let start = line.firstIndex(of: "["), line.last == "]" else { return "" }
        return String(line[line.index(after: start)..<line.index(before: line.endIndex)].prefix(100))
    }
}
