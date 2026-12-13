import Foundation

/// Profile-scoped consent. Only text deliberately approved by the user can be saved.
/// The VPN process records an outcome, never the received message or any credentials.
public struct ConsentStore {
    public enum Outcome: String { case matched, sent, review }
    private let folder: URL
    public init(folder: URL) { self.folder = folder }
    private var preference: URL { folder.appendingPathComponent("approved.txt") }
    private var event: URL { folder.appendingPathComponent("banner-status") }
    private func read(_ url: URL) -> String? {
        guard let meta = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              meta.isRegularFile == true, (meta.fileSize ?? 4097) <= 4096 else { return nil }
        return try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public var text: String { read(preference) ?? "" }
    public var outcome: Outcome? { read(event).flatMap(Outcome.init(rawValue:)) }
    public var observedAt: Date? { try? event.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    public var enabled: Bool { !text.isEmpty && outcome != .review }
    public var requiresReview: Bool { outcome == .review }
    public func revoke() throws {
        if FileManager.default.fileExists(atPath: preference.path) { try FileManager.default.removeItem(at: preference) }
    }
    public func approve(_ input: String) throws {
        let cleaned = Self.canonical(input)
        guard (12...3000).contains(cleaned.utf8.count), cleaned.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data((cleaned + "\n").utf8).write(to: preference, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preference.path)
        if fm.fileExists(atPath: event.path) { try fm.removeItem(at: event) }
    }
}

public extension ConsentStore {
    static func canonical(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    func canConfirm(_ banner: String) -> Bool {
        let original = text
        return !original.isEmpty && !requiresReview && original == Self.canonical(banner)
    }
    func record(_ result: Outcome) throws {
        if result == .review { try revoke() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try Data(result.rawValue.utf8).write(to: event, options: .atomic)
    }
}
