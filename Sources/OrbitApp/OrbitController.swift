import AppKit
import OrbitCore

@MainActor
final class OrbitController: NSObject, NSApplicationDelegate {
    private let dashboard = Dashboard()
    private let defaults = UserDefaults.standard
    private var profile = Profile.load()
    private var namespace: String { (profile?.key ?? "empty") + "." }
    private var consent: ConsentStore? { profile.map { ConsentStore(folder: $0.folder) } }
    private var window: NSWindow!
    private var status = CiscoStatus(state: .unavailable)
    private var report: UpdateReport?
    private var checking = false
    private var polling = false
    private var busy = false
    private var generation = 0
    private var login: LoginFlow?
    private var installer: InstallerFlow?
    private var offeredInstallation = false
    private var timer: Timer?
    private var message: String?
    private var needsReview: Bool { defaults.bool(forKey: namespace + "policyChanged") || consent?.requiresReview == true }
    private var installed: String? { CiscoService.installedVersion() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        window = NSWindow(contentRect: .init(origin: .zero, size: Dashboard.size),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Orbit VPN"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = dashboard
        window.center()
        dashboard.onProfile = { [weak self] in self?.editProfile() }
        dashboard.onPrimary = { [weak self] in self?.performPrimary() }
        dashboard.onCheck = { [weak self] in self?.checkUpdates() }
        dashboard.onDetails = { [weak self] in self?.showDetails() }
        dashboard.onTerms = { [weak self] in self?.showTerms() }
        dashboard.setProfile(name: profile?.organization, host: profile?.host)
        if let data = defaults.data(forKey: namespace + "lastReport") {
            report = try? JSONDecoder().decode(UpdateReport.self, from: data)
        }
        renderUpdates()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        poll()
        if CommandLine.arguments.contains("--check-updates") { checkUpdates() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        installer?.installing == true ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        installer?.stop()
        login?.cancel()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidBecomeActive(_ notification: Notification) {
        if window != nil { poll() }
    }
    private func installMenu() {
        let menu = NSMenu()
        let appMenu = NSMenu()
        let root = NSMenuItem()
        root.submenu = appMenu
        menu.addItem(root)
        appMenu.addItem(withTitle: "关于 Orbit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Orbit", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 Orbit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        let editRoot = NSMenuItem()
        editRoot.submenu = edit
        menu.addItem(editRoot)
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = menu
    }

    private func schedule(_ interval: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: interval, target: self, selector: #selector(timerFired), userInfo: nil, repeats: false)
    }
    @objc private func timerFired() { poll() }
    private func poll() {
        guard let profile = profile else {
            timer?.invalidate()
            dashboard.setConnection(.unconfigured, message: "填写机构名称和 VPN 地址后即可连接。")
            return
        }
        guard !busy, !polling else { return }
        timer?.invalidate()
        let request = generation
        polling = true
        Task {
            let snapshot = await CiscoService.status(host: profile.host)
            polling = false
            guard request == generation && !busy else {
                if !busy { schedule(1) }
                return
            }
            let wasPending = status.hasPendingLogin
            status = snapshot
            switch snapshot.state {
            case .disconnected:
                if wasPending { message = "登录已结束，未建立连接。" }
                dashboard.setConnection(.disconnected, message: message ?? "点击连接，使用机构账号登录。")
            case .connecting:
                message = nil
                dashboard.setConnection(.connecting, message: "另一个 Cisco 会话正在登录。")
            case .connected:
                message = nil
                dashboard.setConnection(.connected, message: snapshot.isTarget ? nil : "检测到其他 Cisco 连接或服务器地址未确认。")
            case .disconnecting: dashboard.setConnection(.disconnecting)
            case .unavailable:
                if CiscoService.clientMissing {
                    dashboard.setConnection(.missing, message: "连接前需要安装 Cisco Secure Client。")
                    if !offeredInstallation, window.attachedSheet == nil, NSApp.modalWindow == nil {
                        offerInstallation(profile)
                        return
                    }
                } else {
                    dashboard.setConnection(.unavailable, message: snapshot.message)
                }
            }
            renderConsent()
            schedule(snapshot.hasPendingLogin || snapshot.state == .connecting ? 3 : NSApp.isActive ? 12 : 35)
        }
    }
    private func editProfile() {
        guard !busy else { return }
        guard let updated = Settings.edit(profile), updated != profile else { return }
        generation += 1
        message = nil
        profile = updated
        offeredInstallation = false
        status = CiscoStatus(state: .unavailable)
        report = defaults.data(forKey: namespace + "lastReport").flatMap { try? JSONDecoder().decode(UpdateReport.self, from: $0) }
        dashboard.setProfile(name: updated.organization, host: updated.host)
        dashboard.setConnection(.checking)
        renderUpdates()
        poll()
    }
    private func performPrimary() {
        guard let profile = profile else { editProfile(); return }
        guard !busy else { return }
        switch status.state {
        case .unavailable:
            if CiscoService.clientMissing { offerInstallation(profile); return }
            dashboard.setConnection(.checking)
            poll()
        case .disconnected:
            startLogin()
        case .connecting: break
        case .connected:
            guard let address = status.server, !status.hasPendingLogin else {
                notice("请在 Cisco 中核实当前连接", "未能确认连接目标，未执行断开操作。")
                return
            }
            let prompt = NSAlert()
            prompt.messageText = status.isTarget ? "断开 VPN？" : "断开当前 Cisco 连接？"
            prompt.informativeText = status.isTarget ? "断开后，使用机构网络的服务可能中断。" : "当前服务器为 \(address)，与当前配置不匹配。"
            prompt.addButton(withTitle: "取消")
            prompt.addButton(withTitle: "断开连接")
            guard prompt.runModal() == .alertSecondButtonReturn else { return }
            busy = true
            generation += 1
            dashboard.setConnection(.disconnecting)
            Task {
                let success = await CiscoService.disconnect(host: profile.host, expectedServer: address)
                busy = false
                message = nil
                poll()
                if !success { notice("未确认断开", "连接可能已变化。请查看最新的 Cisco 状态。") }
            }
        case .disconnecting: break
        }
    }
    private func offerInstallation(_ current: Profile) {
        guard !busy, installer == nil, CiscoService.clientMissing else { return }
        timer?.invalidate()
        generation += 1
        busy = true
        offeredInstallation = true
        let flow = InstallerFlow(profile: current)
        installer = flow
        flow.onFinish = { [weak self] installed in
            guard let self = self else { return }
            self.installer = nil
            self.busy = false
            if installed {
                self.report = nil
                self.defaults.removeObject(forKey: self.namespace + "lastReport")
            }
            self.renderUpdates()
            self.dashboard.setConnection(.checking)
            self.poll()
        }
        flow.present(on: window)
    }

    private func startLogin() {
        guard let profile = profile, login == nil else { return }
        guard !checking else {
            notice("正在检查政策页面", "请在更新检查结束后连接。")
            return
        }
        busy = true
        message = nil
        generation += 1
        timer?.invalidate()
        dashboard.setConnection(.connecting)
        let flow = LoginFlow(profile: profile)
        login = flow
        flow.onApproval = { [weak self] in
            guard let self = self else { return }
            self.defaults.set(false, forKey: self.namespace + "policyChanged")
        }
        flow.onComplete = { [weak self] in
            guard let self = self else { return }
            self.login = nil
            self.busy = false
            self.dashboard.setConnection(.checking)
            self.renderConsent()
            self.poll()
        }
        flow.start(in: window)
    }

    private func renderConsent() {
        dashboard.setTerms(enabled: consent?.enabled == true && !needsReview, changed: needsReview)
    }
    private func renderUpdates() {
        var summary = "检查 Cisco 推荐版本及已配置的机构页面"
        if let report = report {
            var lines = [String]()
            if profile?.downloadURL != nil { lines.append("机构" + report.organization.summary) }
            lines.append(report.cisco.state == .available ? "Cisco 推荐 " + (report.cisco.version ?? "新版") : "Cisco " + report.cisco.summary)
            if profile?.policyURL != nil { lines.append("政策" + report.policy.summary) }
            summary = lines.joined(separator: "   ·   ")
        }
        dashboard.setVersions(installed: installed, organization: report?.organization.version,
                              checking: checking, summary: checking ? "正在检查版本和政策页面…" : summary)
        renderConsent()
    }
    private func checkUpdates() {
        guard !checking else { return }
        checking = true
        let source = profile
        let prefix = namespace
        renderUpdates()
        Task {
            let result = await UpdateChecker.check(installedVersion: installed,
                              previousPolicyDigest: defaults.string(forKey: prefix + "policyDigest"),
                              organizationURL: source?.downloadURL, policyURL: source?.policyURL)
            defer { checking = false; renderUpdates() }
            guard source == profile else { return }
            if result.policy.state == .changed {
                do {
                    try consent?.revoke()
                    defaults.set(true, forKey: prefix + "policyChanged")
                } catch {
                    notice("无法关闭自动确认", "政策页面有变化，请在登录前手动关闭自动确认并核对原文。")
                    return
                }
            }
            if let digest = result.policyDigest { defaults.set(digest, forKey: prefix + "policyDigest") }
            defaults.set(try? JSONEncoder().encode(result), forKey: prefix + "lastReport")
            report = result
        }
    }
    private func showTerms() {
        guard let profile = profile, let consent = consent else { editProfile(); return }
        guard !checking else { notice("正在检查", "请等待检查结束，再更改条款设置。"); return }
        do {
            if try Settings.editConsent(profile, store: consent, changed: needsReview) {
                defaults.set(false, forKey: namespace + "policyChanged")
            }
        } catch { notice("无法保存条款", "请检查本机的文件写入权限。") }
        renderConsent()
    }
    private func showDetails() {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        let title = report.map { "最近检查  " + fmt.string(from: $0.checkedAt) } ?? "尚未检查更新"
        let banner: String
        switch consent?.outcome {
        case .sent: banner = "与授权相同，已发出确认。"
        case .matched: banner = "与授权相同，未自动确认。"
        case .review: banner = "与授权不同，请在下次登录时核对。"
        case nil: banner = "尚无自动确认记录。"
        }
        let alert = NSAlert()
        alert.messageText = "版本与条款"
        alert.informativeText = [
            title,
            report?.organization.detail ?? "机构版本来自配置中的客户端下载页面。",
            report?.cisco.detail ?? "Cisco 5.1 推荐版本来自官方发行说明。",
            report?.policy.detail ?? "首次检查将记录政策页面摘要。",
            "登录条款  " + banner + (consent?.observedAt.map { "  " + fmt.string(from: $0) } ?? "")
        ].joined(separator: "\n\n")
        alert.addButton(withTitle: "完成")
        var urls = [URL]()
        for (label, url) in [("机构来源", profile?.downloadURL), ("Cisco", Optional(UpdateChecker.ciscoURL)), ("政策页面", profile?.policyURL)] {
            if let url = url { alert.addButton(withTitle: label); urls.append(url) }
        }
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertSecondButtonReturn.rawValue
        if urls.indices.contains(index) { NSWorkspace.shared.open(urls[index]) }
    }
    private func notice(_ title: String, _ body: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.runModal()
    }
}
