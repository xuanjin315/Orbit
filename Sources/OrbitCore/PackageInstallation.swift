import Foundation

extension CiscoPackage {
    /// Only called after a separate, explicit acceptance of the license read from this package.
    /// This path never receives a VPN profile, server-provided filename, or an administrator password.
    public func installAfterConsent() async throws {
        try Task.checkCancellation()
        guard CiscoService.clientMissing else { throw Failure.existing }
        guard digest.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil else { throw Failure.changed }
        let args = ["-e", Self.authorization, Self.transaction, file.path, digest, distributionDigest, licenseDigest]
        // Never terminate the system installer on a download timeout or on a second button press.
        let result = await Command.run("/usr/bin/osascript", args, seconds: .infinity)
        guard result?.code == 0 else { throw Failure.install }
        switch result?.output.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "cancelled": throw CancellationError()
        case "installed": break
        default: throw Failure.install
        }
        // The receipt alone does not prove that a usable, signed VPN client is present.
        for _ in 0..<15 {
            if CiscoService.installedVersion() == version, await CiscoService.isTrusted() { return }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        throw Failure.incomplete
    }

    // Pass script and operands separately. Only macOS can display the authorization dialog.
    static let authorization = """
    on run argv
        set cmd to "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=en_US.UTF-8 HOME=/var/root /bin/sh -c " & quoted form of (item 1 of argv) & " orbit-install"
        repeat with idx from 2 to 5
            set cmd to cmd & " " & quoted form of (item idx of argv)
        end repeat
        try
            do shell script cmd with prompt "Orbit 请求安装已验证的 Cisco Secure Client VPN 组件。" with administrator privileges
            return "installed"
        on error number -128
            return "cancelled"
        end try
    end run
    """

    // Check the private, root-owned copy again. Only the exact bytes reviewed by the user
    // can reach installer. No network requests for packages, persistent helpers or login items.
    static let transaction = #"""
    set -eu
    umask 077
    cd /
    test -f "$1" && test ! -L "$1" || exit 1
    stage=$(/usr/bin/mktemp -d /private/var/tmp/OrbitInstall.XXXXXXXX)
    trap '/bin/rm -rf -- "$stage"' EXIT
    pkg="$stage/CiscoVPN.pkg"
    /bin/dd if="$1" of="$pkg" bs=1048576 count=513 2>/dev/null
    test "$(/usr/bin/openssl dgst -sha256 < "$pkg")" = "$2"
    signature=$(/usr/sbin/pkgutil --check-signature "$pkg")
    printf '%s\n' "$signature" | /usr/bin/grep -Eq '^[[:space:]]*1\. Developer ID Installer: Cisco \(DE8Y96K9QP\)$'
    assessment=$(/usr/sbin/spctl -a -t install -vvv "$pkg" 2>&1)
    printf '%s\n' "$assessment" | /usr/bin/grep -Fqx 'source=Notarized Developer ID'
    printf '%s\n' "$assessment" | /usr/bin/grep -Fqx 'origin=Developer ID Installer: Cisco (DE8Y96K9QP)'
    /usr/bin/xar -xf "$pkg" -C "$stage" Distribution Resources/License.rtf
    test "$(/usr/bin/openssl dgst -sha256 < "$stage/Distribution")" = "$3"
    test "$(/usr/bin/openssl dgst -sha256 < "$stage/Resources/License.rtf")" = "$4"
    test ! -e /opt/cisco/secureclient/bin/vpn
    test ! -e /opt/cisco/secureclient/ACManifestVPN.xml
    umask 022
    /usr/sbin/installer -pkg "$pkg" -target / >/dev/null
    """#
}
