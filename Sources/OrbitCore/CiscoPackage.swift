import Foundation
import CryptoKit
import Darwin

/// A short-lived workspace for one installation attempt. Nothing is added to the profile.
public final class InstallerWorkspace {
    public let directory: URL
    public init() throws {
        let fm = FileManager.default
        directory = fm.temporaryDirectory.appendingPathComponent("Orbit-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    public func discard() { try? FileManager.default.removeItem(at: directory) }
    deinit { discard() }
}

public struct CiscoPackage {
    public let version: String
    public let licenseRTF: Data
    let distributionDigest: String
    let licenseDigest: String
    let file: URL
    let digest: String
    // Keep staged files alive until the last reference is released.
    private let workspace: InstallerWorkspace

    enum Failure: LocalizedError {
        case archive, signature, components, version, license, changed, existing, install, incomplete
        var errorDescription: String? {
            switch self {
            case .archive: return "文件格式不受支持。请使用单个 .pkg 或仅含一个顶层安装包的 .pkg.zip。"
            case .signature: return "未能通过 Cisco 安装签名、Apple 公证或系统安全检查。已停止安装。"
            case .components: return "自动安装只支持 Cisco 5.x VPN 核心包及其配套界面。多模块版本请按机构说明手动安装。"
            case .version: return "安装包中的 VPN 版本与下载链接不符。请核对机构发布页。"
            case .license: return "无法读取安装包的许可协议。请按机构说明手动安装。"
            case .changed: return "安装文件有变化，已停止安装。请重新下载。"
            case .existing: return "检测到已有的 Cisco VPN 组件，已停止安装。请返回主窗口检查。"
            case .install: return "macOS 未完成安装。请核对管理员权限、系统兼容性及现有 Cisco 安装记录。"
            case .incomplete: return "安装器已结束，但尚未确认 VPN 核心版本和签名。请按系统提示允许 Cisco 扩展并检查客户端。"
            }
        }
    }

    static func member(in list: String) throws -> String {
        // Read a single member to stdout. Neither paths nor symlinks from the archive are materialized.
        let entries = list.split(separator: "\n").map(String.init)
        guard let name = entries.first(where: { !$0.hasPrefix("__MACOSX/") }),
              name.range(of: #"\A[A-Za-z0-9][A-Za-z0-9_. -]{0,195}\.[pP][kK][gG]\z"#, options: .regularExpression) != nil,
              entries.count <= 3, Set(entries).count == entries.count,
              entries.allSatisfy({ $0 == name || $0 == "__MACOSX/" || $0 == "__MACOSX/._" + name }) else {
            throw Failure.archive
        }
        return name
    }

    private static func unpack(_ zip: URL, in folder: URL) async throws -> URL {
        guard let list = await Command.run("/usr/bin/unzip", ["-Z1", zip.path], seconds: 12),
              list.code == 0 else { throw Failure.archive }
        let name = try member(in: list.output)
        try Task.checkCancellation()
        let pkg = folder.appendingPathComponent("verified.pkg")
        let fd = open(pkg.path, O_WRONLY | O_EXCL | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.archive }
        let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let result = await Command.run("/usr/bin/unzip", ["-p", zip.path, name], seconds: 90, outputFile: out)
        try out.close()
        guard result?.code == 0 else { throw Failure.archive }
        return pkg
    }

    static func trusted(signature: String, assessment: String) -> Bool {
        let lines = signature.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let verdict = assessment.components(separatedBy: .newlines)
        return lines.contains("1. Developer ID Installer: Cisco (DE8Y96K9QP)")
            && verdict.contains("source=Notarized Developer ID")
            && verdict.contains("origin=Developer ID Installer: Cisco (DE8Y96K9QP)")
    }

    static func version(in distribution: Data, expected: String?) throws -> String {
        let vpn = "com.cisco.pkg.anyconnect.vpn"
        let gui = "com.cisco.pkg.secureclient.gui"
        guard distribution.count < 1_048_576,
              let document = try? XMLDocument(data: distribution, options: [.nodeLoadExternalEntitiesNever]),
              let refs = try? document.nodes(forXPath: "/installer-gui-script//pkg-ref") as? [XMLElement],
              refs.allSatisfy({ [vpn, gui].contains($0.attribute(forName: "id")?.stringValue ?? "") }),
              let licenses = try? document.nodes(forXPath: "/installer-gui-script/license/@file"),
              licenses.count == 1, licenses.first?.stringValue == "License.rtf" else { throw Failure.components }
        let modules = refs.filter { $0.attribute(forName: "version") != nil }
        let cores = modules.filter { $0.attribute(forName: "id")?.stringValue == vpn }
        guard (1...2).contains(modules.count), cores.count == 1,
              cores[0].stringValue == "#vpn_module.pkg",
              modules.allSatisfy({ $0.attribute(forName: "id")?.stringValue == vpn || $0.stringValue == "#gui_module.pkg" }),
              let version = cores[0].attribute(forName: "version")?.stringValue,
              version.range(of: #"\A5(?:\.[0-9]{1,5}){3}\z"#, options: .regularExpression) != nil
        else { throw Failure.components }
        if let expected = expected, version.compare(expected, options: .numeric) != .orderedSame { throw Failure.version }
        return version
    }

    private static func sha256(_ file: URL) throws -> String {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.archive }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              (1...536_870_912).contains(info.st_size) else { throw Failure.archive }
        var hash = SHA256()
        var count = 0
        while let bytes = try input.read(upToCount: 1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            count += bytes.count
            guard count <= info.st_size else { throw Failure.changed }
            hash.update(data: bytes)
        }
        guard count == info.st_size else { throw Failure.changed }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func verify(download: URL, source: URL, workspace: InstallerWorkspace) async throws -> CiscoPackage {
        let folder = workspace.directory
        guard download.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
              ["client.pkg", "client.pkg.zip"].contains(download.lastPathComponent) else { throw Failure.archive }
        try Task.checkCancellation()
        let file = download.pathExtension == "zip" ? try await unpack(download, in: folder) : download
        let digest = try sha256(file)
        guard let check = await Command.run("/usr/sbin/pkgutil", ["--check-signature", file.path], seconds: 45),
              check.code == 0,
              let assessment = await Command.run("/usr/sbin/spctl", ["-a", "-t", "install", "-vvv", file.path],
                                                 seconds: 90, includeErrors: true), assessment.code == 0,
              trusted(signature: check.output, assessment: assessment.output) else { throw Failure.signature }
        try Task.checkCancellation()
        // Only inspect metadata after macOS accepts the package. No installer scripts run here.
        guard await Command.run("/usr/bin/xar", ["-xf", file.path, "-C", folder.path, "Distribution", "Resources/License.rtf"],
                                seconds: 20)?.code == 0 else { throw Failure.components }
        let distribution = try Data(contentsOf: folder.appendingPathComponent("Distribution"))
        let version = try version(in: distribution, expected: UpdateChecker.packageVersion(source))
        let rtf = try Data(contentsOf: folder.appendingPathComponent("Resources/License.rtf"))
        guard (40...1_048_576).contains(rtf.count) else { throw Failure.license }
        guard try sha256(file) == digest else { throw Failure.changed }
        func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        return CiscoPackage(version: version, licenseRTF: rtf, distributionDigest: hash(distribution),
                            licenseDigest: hash(rtf), file: file, digest: digest, workspace: workspace)
    }
}
