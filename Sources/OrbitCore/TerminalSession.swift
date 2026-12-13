import Darwin
import Foundation

/// A single, interactive Cisco login. The owner verifies CiscoService.isTrusted()
/// before starting, retains the session until onExit, and never logs the stream.
public final class TerminalSession {
    private let channel = Channel()

    public init() {}

    public func start(host: String, onOutput: @escaping (String) -> Void,
                      onExit: @escaping (Int32) -> Void) throws {
        guard host.utf8.count < 512,
              host.range(of: #"\A[A-Za-z0-9][A-Za-z0-9.-]*(?::[0-9]{1,5})?(?:/[A-Za-z0-9_~-][A-Za-z0-9._~-]*)*\z"#,
                         options: .regularExpression) != nil else { throw POSIXError(.EINVAL) }
        try channel.start(host, onOutput, onExit)
    }

    /// Only a single line can be submitted. Empty input selects a Cisco default.
    @discardableResult
    public func sendLine(_ line: String) -> Bool { channel.send(line) }
    public func cancel() { channel.cancel() }
    deinit { channel.releaseOwner() }
}

private final class Channel {
    private let queue = DispatchQueue(label: "Orbit.CiscoPTY")
    private var master: Int32 = -1
    private var child: pid_t = -1
    private var timer: DispatchSourceTimer?
    private var pending = [UInt8]()
    private var stopTime: TimeInterval?
    private var output: ((String) -> Void)?
    private var exitHandler: ((Int32) -> Void)?

    func start(_ host: String, _ output: @escaping (String) -> Void, _ exit: @escaping (Int32) -> Void) throws {
        try queue.sync {
            guard child == -1 else { throw POSIXError(.EALREADY) }
            let fd = posix_openpt(O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw failure(errno) }
            defer { if child < 1 { close(fd) } }
            guard grantpt(fd) == 0, unlockpt(fd) == 0 else { throw failure(errno) }
            var name = [CChar](repeating: 0, count: Int(PATH_MAX))
            try check(ptsname_r(fd, &name, name.count))
            let slave = open(name, O_RDWR | O_NOCTTY | O_CLOEXEC)
            guard slave >= 0 else { throw failure(errno) }
            defer { close(slave) }
            guard suppressEcho(slave) else { throw failure(errno) }
            var size = winsize(ws_row: 32, ws_col: 200, ws_xpixel: 0, ws_ypixel: 0)
            _ = ioctl(slave, TIOCSWINSZ, &size)
            child = try spawn(host: host, tty: String(cString: name))
            master = fd
            self.output = output
            exitHandler = exit
            // One serial owner handles writes, draining, cancellation, and waitpid.
            // Keep the reaper alive after the UI releases its session.
            let monitor = DispatchSource.makeTimerSource(queue: queue)
            monitor.schedule(deadline: .now(), repeating: .milliseconds(35), leeway: .milliseconds(8))
            monitor.setEventHandler { [self] in poll() }
            timer = monitor
            monitor.resume()
        }
    }

    private func spawn(host: String, tty: String) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        // Open the slave in the child session so /dev/tty also points to this PTY.
        let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
        var mask = sigset_t()
        var defaults = sigset_t()
        for sig in [SIGHUP, SIGTERM, SIGINT, SIGPIPE] { sigaddset(&defaults, sig) }
        try check(posix_spawnattr_setsigmask(&attributes, &mask))
        try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, tty, O_RDWR, 0))
        try check(posix_spawn_file_actions_adddup2(&actions, STDIN_FILENO, STDOUT_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, STDIN_FILENO, STDERR_FILENO))

        let path = "/opt/cisco/secureclient/bin/vpn"
        let env = ["LC_ALL=en_US.UTF-8", "TERM=dumb", "HOME=\(NSHomeDirectory())", "PATH=/usr/bin:/bin:/usr/sbin:/sbin"]
        let arguments: [String] = [path, "connect", host]
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = env.map { strdup($0) } + [nil]
        defer { for ptr in argv + envp { free(ptr) } }
        guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else { throw POSIXError(.ENOMEM) }
        var pid: pid_t = 0
        try check(posix_spawn(&pid, path, &actions, &attributes, argv, envp))
        return pid
    }

    private func failure(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    private func check(_ code: Int32) throws {
        if code != 0 { throw failure(code == -1 ? errno : code) }
    }

    private func suppressEcho(_ fd: Int32) -> Bool {
        var settings = termios()
        guard tcgetattr(fd, &settings) == 0 else { return false }
        settings.c_lflag &= ~tcflag_t(ECHO | ECHONL | ECHOE | ECHOK | ECHOCTL | ECHOPRT)
        return tcsetattr(fd, TCSANOW, &settings) == 0
    }

    func send(_ line: String) -> Bool {
        guard line.utf8.count < Int(MAX_CANON),
              !line.utf8.contains(where: { $0 < 32 || $0 == 127 }) else { return false }
        return queue.sync {
            guard child > 0, master >= 0, stopTime == nil, suppressEcho(master) else { return false }
            var bytes = Array(line.utf8)
            bytes.append(10)
            defer {
                bytes.withUnsafeMutableBytes { ptr in
                    _ = memset_s(ptr.baseAddress, ptr.count, 0, ptr.count)
                }
            }
            let written = bytes.withUnsafeBytes { Darwin.write(master, $0.baseAddress, $0.count) }
            if written != bytes.count { stop(); return false }
            return true
        }
    }

    func cancel() { queue.sync { stop() } }

    // Releasing a callback may itself release its owner on the channel queue.
    func releaseOwner() { queue.async { self.stop() } }

    private func stop() {
        guard child > 0, stopTime == nil else { return }
        stopTime = ProcessInfo.processInfo.systemUptime
        kill(child, SIGTERM)
        if master >= 0 { close(master); master = -1 }
    }

    private func poll() {
        guard child > 0 else { return }
        var status: Int32 = 0
        let result = waitpid(child, &status, WNOHANG)
        if result < 0 && errno == EINTR { return }
        let done = result != 0
        if master >= 0 { drain(final: done) }
        if !done {
            if let start = stopTime, ProcessInfo.processInfo.systemUptime - start > 0.8 {
                kill(child, SIGKILL)
            }
            return
        }
        if master >= 0 { close(master); master = -1 }
        child = 0
        timer?.cancel()
        timer = nil
        let sig = status & 0x7f
        let code = result < 0 || stopTime != nil ? 1 : (sig == 0 ? (status >> 8) & 255 : 128 + sig)
        if let exitHandler = exitHandler { DispatchQueue.main.async { exitHandler(code) } }
        output = nil
        exitHandler = nil
    }

    private func drain(final: Bool) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while pending.count < 65536 {
            let count = Darwin.read(master, &buffer, buffer.count)
            if count > 0 { pending.append(contentsOf: buffer.prefix(count)) }
            else if count < 0 && errno == EINTR { continue }
            else { break }
        }
        var end = pending.count
        // Preserve a partial UTF-8 scalar at the boundary of two reads.
        if !final && end > 0 {
            var lead = end - 1
            while lead > 0 && pending[lead] & 0xc0 == 0x80 { lead -= 1 }
            let byte = pending[lead]
            let width = byte >= 0xf0 ? 4 : (byte >= 0xe0 ? 3 : (byte >= 0xc0 ? 2 : 1))
            if lead + width > end { end = lead }
        }
        guard end > 0, let output = output else { return }
        let text = String(decoding: pending.prefix(end), as: UTF8.self)
        pending.removeFirst(end)
        DispatchQueue.main.async { output(text) }
    }
}
