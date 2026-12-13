import AppKit
import OrbitCore

/// One connection attempt. Credentials go directly from the active field to the signed VPN process.
@MainActor final class LoginFlow {
    private let profile: Profile
    private let sheet: LoginSheet
    private let process = TerminalSession()
    private let consent: ConsentStore
    private var parser = LoginProtocol()
    private var pending: LoginEvent?
    private var burst: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var reportedConnected = false
    private var finished = false
    private var failed = false
    private var seenBanner = false
    var onComplete: (() -> Void)?
    var onApproval: (() -> Void)?

    init(profile: Profile) {
        self.profile = profile
        self.consent = ConsentStore(folder: profile.folder)
        self.sheet = LoginSheet(organization: profile.organization, host: profile.host)
    }

    func start(in window: NSWindow) {
        sheet.onCancel = { [weak self] in self?.cancel() }
        sheet.onSubmit = { [weak self] value in self?.submit(value) }
        sheet.showWaiting("正在验证 Cisco 客户端…")
        sheet.present(on: window)
        Task {
            let trusted = await CiscoService.isTrusted()
            guard !finished else { return }
            guard trusted else { fail("无法验证 Cisco VPN 客户端签名，请检查安装。"); return }
            sheet.showWaiting("正在联系 VPN 服务器…")
            do {
                try process.start(host: profile.host, onOutput: { [weak self] text in
                    self?.receive(text)
                }, onExit: { [weak self] _ in
                    self?.exited()
                })
                setDeadline(seconds: 35)
            } catch {
                fail("无法启动 Cisco 登录会话。请检查客户端和系统权限。")
            }
        }
    }

    private func receive(_ text: String) {
        guard !finished, !failed else { return }
        parser.append(text)
        burst?.cancel()
        burst = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 65_000_000) } catch { return }
            self?.displayPrompt()
        }
    }

    private func displayPrompt() {
        guard !finished, !failed, let event = parser.next() else { return }
        deadline?.cancel()
        pending = event
        switch event {
        case let .username(name):
            sheet.showInput(title: "账号", message: name.isEmpty ? "输入机构提供的登录账号。" : "留空并继续可使用 Cisco 显示的默认账号。",
                            secure: false, placeholder: name.isEmpty ? "登录账号" : name, button: "继续")
        case .password:
            sheet.showInput(title: "密码", message: "输入机构账号的密码。Orbit 不会保存密码。",
                            secure: true, placeholder: "密码", button: "继续")
        case .secondPassword:
            sheet.showInput(title: "二次验证", message: "输入验证码或机构指定的推送指令，例如 push。",
                            secure: true, placeholder: "验证码或推送指令", button: "验证")
        case .verification:
            sheet.showInput(title: "身份验证", message: "请按机构要求输入本次验证信息。",
                            secure: true, placeholder: "验证码", button: "验证")
        case let .group(defaultValue, choices):
            sheet.showInput(title: "连接组", message: choices.isEmpty ? "请填写机构提供的连接组。" : choices,
                            secure: false, placeholder: defaultValue.isEmpty ? "组名或编号" : defaultValue, button: "继续")
        case let .banner(text):
            let repeatPrompt = seenBanner
            seenBanner = true
            if !repeatPrompt, consent.canConfirm(text) {
                pending = nil
                if process.sendLine("y") {
                    try? consent.record(.sent)
                    sheet.showWaiting("条款与授权一致，正在建立连接…")
                    setDeadline(seconds: 60)
                } else { fail("未能发送确认，请重新连接。") }
            } else {
                if consent.enabled && !consent.canConfirm(text) { try? consent.record(.review) }
                let title = consent.requiresReview ? "条款已变化，请重新确认" : "使用条款"
                let canSave = (12...3000).contains(ConsentStore.canonical(text).utf8.count)
                sheet.showDecision(title: title, message: text, accept: "同意并连接", decline: "不同意", mayRemember: canSave)
            }
        case .browser:
            sheet.showWaiting("请在机构登录页面完成身份验证。")
            setDeadline(seconds: 180)
        case .failed(let error): fail(error)
        case .connected:
            reportedConnected = true
            // Let Cisco finish flushing its last notices before releasing its PTY.
            deadline = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                self?.finish()
            }
        }
    }

    private func submit(_ value: String) {
        guard !failed, !finished, let event = pending else { return }
        guard value.rangeOfCharacter(from: .controlCharacters) == nil, value.utf8.count < 1024 else {
            fail("输入中包含换行、控制字符或长度超限，请重新登录。")
            return
        }
        pending = nil
        var waiting = "正在验证…"
        switch event {
        case .banner(let text):
            guard value == "y" || value == "n" else { cancel(); return }
            if value == "y" && sheet.rememberApproval {
                do {
                    try consent.approve(text)
                    onApproval?()
                } catch {
                    fail("无法在本机保存授权。请重新登录并使用本次确认。")
                    return
                }
            }
            waiting = value == "y" ? "正在建立 VPN 连接…" : "正在结束登录…"
        case .secondPassword, .verification:
            waiting = "正在等待验证。如已请求推送，请在设备上批准本次登录。"
        case .username, .group, .password: break
        default: return
        }
        guard process.sendLine(value) else { fail("登录会话已结束，请重新连接。"); return }
        if case .banner = event, value == "n" { finish(); return }
        sheet.showWaiting(waiting)
        setDeadline(seconds: 120)
    }
    private func setDeadline(seconds: UInt64) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            self?.fail("服务器没有返回可识别的登录提示，请检查网络或联系机构 IT。")
        }
    }
    private func exited() {
        guard !failed, !finished else { return }
        burst?.cancel()
        displayPrompt()
        if reportedConnected { finish() }
        else if !finished && !failed { fail("登录会话已结束，请重新连接或核对机构认证方式。") }
    }
    private func fail(_ reason: String) {
        guard !finished, !failed else { return }
        failed = true
        deadline?.cancel()
        burst?.cancel()
        process.cancel()
        sheet.showFailure(reason)
    }
    func cancel() {
        guard !finished else { return }
        process.cancel()
        finish()
    }
    private func finish() {
        guard !finished else { return }
        finished = true
        deadline?.cancel()
        burst?.cancel()
        pending = nil
        sheet.dismiss()
        onComplete?()
    }
}
