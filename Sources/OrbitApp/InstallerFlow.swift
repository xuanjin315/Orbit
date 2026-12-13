import AppKit
import OrbitCore

/// One sheet for discovery, download, verification, license review and installation.
/// No operation (including a retry) is triggered by a timer or by a default Return button.
@MainActor final class InstallerFlow: NSObject {
    private enum Step { case source, resolving, otherHost, downloading, verifying, license, installing, done, failed, closed }
    private var step: Step = .source
    private var worker: Task<Void, Never>?
    private var candidate: URL?
    private var workspace: InstallerWorkspace?
    private var product: CiscoPackage?
    private let surface = SheetSurface(frame: NSRect(x: 0, y: 0, width: 544, height: 400))
    private let panel: NSPanel
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let source = NSTextField()
    private let fieldBox = NSView()
    private let tip = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let scroll = NSScrollView()
    private let details = NSTextView()
    private let submit = SheetButton(primary: true)
    private let cancel = SheetButton(primary: false)
    private let icon = NSImageView()
    private let organization: String
    var onFinish: ((Bool) -> Void)?
    var installing: Bool { step == .installing }

    init(profile: Profile) {
        organization = profile.organization
        panel = NSPanel(contentRect: surface.bounds, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        panel.title = "安装 Cisco Secure Client"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = SheetSurface.background
        panel.contentView = surface
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = SheetSurface.accent
        surface.place(icon, 29, 25, 34, 34)
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = .white
        surface.place(title, 77, 18, 437, 28)
        subtitle.font = .systemFont(ofSize: 13, weight: .medium)
        subtitle.textColor = SheetSurface.accent
        subtitle.lineBreakMode = .byTruncatingTail
        surface.place(subtitle, 78, 48, 436, 20)
        note.font = .systemFont(ofSize: 15, weight: .medium)
        note.textColor = .white
        surface.place(note, 31, 104, 482, 60)
        fieldBox.wantsLayer = true
        fieldBox.layer?.cornerRadius = 8
        fieldBox.layer?.borderColor = SheetSurface.accent.withAlphaComponent(0.55).cgColor
        fieldBox.layer?.borderWidth = 1
        fieldBox.layer?.backgroundColor = NSColor(white: 1, alpha: 0.045).cgColor
        surface.place(fieldBox, 31, 167, 482, 45)
        source.frame = NSRect(x: 10, y: 10, width: 462, height: 23)
        source.isBordered = false
        source.drawsBackground = false
        source.usesSingleLineMode = true
        source.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        source.textColor = .white
        source.isAutomaticTextCompletionEnabled = false
        source.stringValue = profile.downloadPage
        source.placeholderString = "https://example.org/downloads"
        source.setAccessibilityLabel("机构下载页或安装包直链")
        fieldBox.addSubview(source)
        tip.font = .systemFont(ofSize: 13)
        surface.place(tip, 31, 229, 482, 87)
        surface.place(progress, 31, 174, 482, 16)
        progress.style = .bar
        progress.minValue = 0
        progress.maxValue = 1
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        surface.place(scroll, 26, 158, 490, 158)
        details.drawsBackground = false
        details.isEditable = false
        details.isSelectable = true
        details.isHorizontallyResizable = false
        details.isVerticallyResizable = true
        details.autoresizingMask = [.width]
        details.textContainer?.widthTracksTextView = true
        details.linkTextAttributes = [.foregroundColor: SheetSurface.accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        scroll.documentView = details
        surface.place(cancel, 253, 335, 112, 40)
        surface.place(submit, 375, 335, 138, 40)
        submit.target = self
        submit.action = #selector(advance)
        cancel.target = self
        cancel.action = #selector(stop)
        cancel.keyEquivalent = "\u{1b}"
    }

    func present(on window: NSWindow) {
        showSource()
        window.beginSheet(panel)
        if source.stringValue.isEmpty { panel.makeFirstResponder(source) }
        else { panel.makeFirstResponder(cancel) }
    }

    private func show(_ next: Step, _ symbol: String, _ heading: String, _ sub: String, _ body: String,
                      tip hint: String = "", primary: String = "", secondary: String = "取消") {
        guard step != .closed else { return }
        step = next
        panel.makeFirstResponder(nil)
        title.stringValue = heading
        subtitle.stringValue = sub
        subtitle.toolTip = sub
        note.stringValue = body
        tip.stringValue = hint
        tip.textColor = SheetSurface.secondary
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        fieldBox.isHidden = next != .source
        scroll.isHidden = next != .license && next != .otherHost
        progress.stopAnimation(nil)
        progress.isHidden = ![.resolving, .downloading, .verifying, .installing].contains(next)
        progress.isIndeterminate = true
        if !progress.isHidden { progress.startAnimation(nil) }
        for (button, caption) in [(submit, primary), (cancel, secondary)] {
            button.title = caption
            button.isHidden = caption.isEmpty
            button.isEnabled = !caption.isEmpty
            button.needsDisplay = true
        }
        cancel.frame.origin.x = primary.isEmpty ? 401 : 253
        cancel.keyEquivalent = secondary.isEmpty ? "" : "\u{1b}"
    }

    private func showSource(_ error: String? = nil) {
        product = nil
        workspace = nil
        candidate = nil
        let hint = "支持机构授权的 HTTPS 网页和 .pkg、.pkg.zip 直链。Orbit 会核验 Cisco 签名和 Apple 公证，安装前会请你阅读许可并在 macOS 中授权。"
        show(.source, "arrow.down.app", "安装 Cisco Secure Client？", organization + "  ·  VPN 核心组件",
             "Orbit 需要 Cisco 才能连接 VPN。\n请核对机构提供的 Mac 下载地址。",
             tip: error ?? hint, primary: "确认下载", secondary: "稍后")
        if error != nil { tip.textColor = .systemOrange }
    }

    private func showText(_ text: String, license: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.lineBreakMode = license ? .byWordWrapping : .byCharWrapping
        let content = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: SheetSurface.secondary, .paragraphStyle: style
        ])
        if license, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let url = match.url, url.scheme == "https", url.host == "www.cisco.com", url.user == nil {
                    content.addAttribute(.link, value: url, range: match.range)
                }
            }
        }
        details.frame = NSRect(origin: .zero, size: scroll.contentSize)
        details.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        details.textStorage?.setAttributedString(content)
        details.scrollToBeginningOfDocument(nil)
        panel.makeFirstResponder(details)
    }

    @objc private func advance() {
        switch step {
        case .source:
            let text = (source.currentEditor()?.string ?? source.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: text), InstallerDownload.isValidSource(url) else {
                showSource("请填写有效的 HTTPS 地址，不能包含账号、密码、参数或锚点。")
                panel.makeFirstResponder(source)
                return
            }
            show(.resolving, "magnifyingglass", "正在查找安装包", url.host ?? "", "正在检查下载来源…")
            worker = Task {
                do {
                    let file = try await InstallerDownload.resolve(url)
                    try Task.checkCancellation()
                    guard step == .resolving else { return }
                    if file.host?.lowercased() != url.host?.lowercased() {
                        candidate = file
                        show(.otherHost, "globe", "确认下载来源", "Cisco Secure Client  ·  macOS",
                             "下载文件位于另一个域名。\n请核对下方地址，确认后才会访问该网站。", primary: "继续下载")
                        showText("机构网页\n" + (url.host ?? "") + "\n\n下载地址\n" + file.absoluteString)
                    } else { download(file) }
                } catch { failed(error) }
            }
        case .otherHost:
            if let file = candidate { download(file) }
        case .license:
            guard let package = product else { return }
            show(.installing, "lock.shield", "正在安装 Cisco Secure Client", "VPN  ·  " + package.version,
                 "请在 macOS 的系统对话框中授权安装。Orbit 不会读取管理员密码。",
                 tip: "安装结束后会自动核验 VPN 核心和客户端签名。请等待系统完成操作。", secondary: "")
            worker = Task {
                do {
                    try await package.installAfterConsent()
                    product = nil
                    show(.done, "checkmark.shield", "Cisco Secure Client 已安装", "VPN  ·  " + package.version,
                         "已核验本机 VPN 核心和 Cisco 签名。若系统提示，请允许 Cisco 网络扩展和后台项目。",
                         tip: "返回主窗口后即可检查服务状态并连接。", primary: "完成", secondary: "")
                } catch { failed(error) }
            }
        case .done, .failed: finish()
        default: break
        }
    }

    private func download(_ file: URL) {
        show(.downloading, "arrow.down.circle", "正在下载 Cisco Secure Client", file.host ?? "",
             "正在接收安装包…", tip: "下载完成后将验证文件，在你同意许可前不会开始安装。")
        worker = Task {
            do {
                let workspace = try InstallerWorkspace()
                self.workspace = workspace
                let local = try await InstallerDownload.fetch(file, to: workspace.directory) { [weak self] value in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.step == .downloading, let value = value else { return }
                        self.progress.isIndeterminate = false
                        self.progress.doubleValue = value
                        self.note.stringValue = "已下载  \(Int(value * 100))%"
                    }
                }
                try Task.checkCancellation()
                show(.verifying, "checkmark.shield", "正在验证安装包", file.host ?? "",
                     "正在检查 Cisco 签名、Apple 公证和 VPN 组件…")
                let verified = try await CiscoPackage.verify(download: local, source: file, workspace: workspace)
                try Task.checkCancellation()
                guard let text = NSAttributedString(rtf: verified.licenseRTF, documentAttributes: nil)?.string,
                      text.utf8.count >= 40, text.contains("Cisco") else {
                    showSource("无法显示 Cisco 软件许可，已停止安装。请按机构说明手动安装。")
                    return
                }
                product = verified
                show(.license, "checkmark.shield", "Cisco 软件许可", "VPN  " + verified.version + "  ·  " + (file.host ?? ""),
                     "签名及公证已核验，机构版本可能并非最新版。请阅读许可，同意后由 macOS 授权安装 VPN 核心和配套界面。",
                     primary: "同意并安装", secondary: "不同意")
                showText(text, license: true)
            } catch { failed(error) }
        }
    }

    private func failed(_ error: Error) {
        guard step != .closed else { return }
        product = nil
        workspace = nil
        if error is CancellationError { finish(); return }
        if installing {
            show(.failed, "exclamationmark.triangle", "未确认安装完成", "Cisco Secure Client",
                 "请返回主窗口检查客户端状态。", tip: error.localizedDescription, primary: "返回", secondary: "")
            return
        }
        showSource(error.localizedDescription)
    }

    @objc func stop() {
        guard !installing else { return }
        worker?.cancel()
        finish()
    }

    private func finish() {
        guard step != .closed else { return }
        let success = step == .done
        step = .closed
        product = nil
        workspace?.discard()
        workspace = nil
        worker = nil
        progress.stopAnimation(nil)
        panel.sheetParent?.endSheet(panel)
        onFinish?(success)
    }
}
