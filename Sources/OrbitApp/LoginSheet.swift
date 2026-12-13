import AppKit

/// One prompt at a time. Transport, prompt parsing and persistent consent belong to the caller.
@MainActor final class LoginSheet: NSObject {
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private(set) var rememberApproval = false

    private enum Mode { case input, waiting, decision, failure, closed }
    private var mode: Mode = .waiting
    private let panel: NSPanel
    private let surface = SheetSurface(frame: NSRect(x: 0, y: 0, width: 532, height: 388))
    private let heading = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let progress = NSProgressIndicator()
    private let scroll = NSScrollView()
    private let body = NSTextView()
    private let inputBox = NSView()
    private var field: NSTextField?
    private let remember = NSButton(checkboxWithTitle: "以后自动确认相同条款", target: nil, action: nil)
    private let submit = SheetButton(primary: true)
    private let cancel = SheetButton(primary: false)

    init(organization: String, host: String) {
        panel = NSPanel(contentRect: surface.bounds, styleMask: [.titled, .fullSizeContentView],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "Orbit 登录"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = SheetSurface.background
        panel.contentView = surface

        let site = NSTextField(labelWithString: organization.isEmpty ? "VPN" : organization)
        site.font = .systemFont(ofSize: 15, weight: .semibold)
        site.textColor = SheetSurface.accent
        site.lineBreakMode = .byTruncatingTail
        site.toolTip = site.stringValue
        let server = NSTextField(labelWithString: host)
        server.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        server.textColor = SheetSurface.secondary
        server.lineBreakMode = .byTruncatingMiddle
        server.toolTip = host
        server.isSelectable = true
        surface.place(site, 75, 22, 426, 21)
        surface.place(server, 75, 45, 426, 18)
        surface.place(icon, 30, 25, 32, 32)
        icon.imageScaling = .scaleProportionallyUpOrDown
        progress.style = .spinning
        progress.isIndeterminate = true
        progress.isDisplayedWhenStopped = false
        progress.controlSize = .regular
        surface.place(progress, 31, 26, 30, 30)

        heading.font = .systemFont(ofSize: 23, weight: .semibold)
        heading.textColor = .white
        heading.lineBreakMode = .byTruncatingTail
        surface.place(heading, 29, 105, 474, 33)
        surface.place(scroll, 26, 147, 478, 155)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        body.isEditable = false
        body.isSelectable = true
        body.isRichText = false
        body.drawsBackground = false
        body.minSize = .zero
        body.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        body.isHorizontallyResizable = false
        body.isVerticallyResizable = true
        body.autoresizingMask = [.width]
        body.textContainer?.widthTracksTextView = true
        body.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = body

        surface.place(inputBox, 31, 235, 470, 47)
        inputBox.wantsLayer = true
        inputBox.layer?.cornerRadius = 9
        inputBox.layer?.backgroundColor = NSColor(white: 1, alpha: 0.045).cgColor
        inputBox.layer?.borderColor = SheetSurface.accent.withAlphaComponent(0.64).cgColor
        inputBox.layer?.borderWidth = 1
        surface.place(remember, 31, 335, 213, 24)
        remember.attributedTitle = NSAttributedString(string: remember.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white
        ])
        remember.contentTintColor = SheetSurface.accent
        surface.place(cancel, 272, 327, 108, 40)
        surface.place(submit, 389, 327, 112, 40)
        submit.target = self
        submit.action = #selector(confirm)
        cancel.target = self
        cancel.action = #selector(secondary)
        cancel.keyEquivalent = "\u{1b}"
        showWaiting("正在联系服务器…")
    }

    func present(on window: NSWindow) {
        guard mode != .closed, panel.sheetParent == nil else { return }
        window.beginSheet(panel)
        focusInput()
    }

    func dismiss() {
        guard mode != .closed else { return }
        mode = .closed
        clearField()
        remember.state = .off
        rememberApproval = false
        progress.stopAnimation(nil)
        if let parent = panel.sheetParent { parent.endSheet(panel) }
        else { panel.orderOut(nil) }
    }

    func showInput(title: String, message: String, secure: Bool, placeholder: String, button: String) {
        guard mode != .closed else { return }
        configure(.input, title: title, message: message, primary: button, secondary: "取消")
        let frame = NSRect(x: 13, y: 11, width: 444, height: 24)
        let input: NSTextField = secure ? NSSecureTextField(frame: frame) : NSTextField(frame: frame)
        input.placeholderString = placeholder
        input.setAccessibilityLabel(title)
        input.font = .systemFont(ofSize: 16)
        input.textColor = .white
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.usesSingleLineMode = true
        input.isAutomaticTextCompletionEnabled = false
        input.target = self
        input.action = #selector(confirm)
        inputBox.addSubview(input)
        field = input
        panel.initialFirstResponder = input
        focusInput()
    }

    func showWaiting(_ message: String) {
        guard mode != .closed else { return }
        configure(.waiting, title: "正在连接", message: message, primary: "", secondary: "取消")
    }

    func showDecision(title: String, message: String, accept: String, decline: String, mayRemember: Bool = true) {
        guard mode != .closed else { return }
        configure(.decision, title: title, message: message, primary: accept, secondary: decline)
        remember.isHidden = !mayRemember
        panel.makeFirstResponder(body)
    }

    func showFailure(_ message: String) {
        guard mode != .closed else { return }
        configure(.failure, title: "连接未完成", message: message, primary: "关闭", secondary: "")
    }

    private func configure(_ next: Mode, title: String, message: String, primary: String, secondary: String) {
        mode = next
        clearField()
        rememberApproval = false
        remember.isHidden = true
        remember.state = .off
        inputBox.isHidden = next != .input
        icon.isHidden = next == .waiting
        if next == .waiting { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        let symbol = next == .failure ? "exclamationmark.triangle" : next == .decision ? "doc.text" : "lock.shield"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = next == .failure ? .systemOrange : SheetSurface.accent
        heading.stringValue = title
        heading.toolTip = title
        scroll.frame.size.height = next == .input ? 75 : 155
        body.frame = NSRect(origin: .zero, size: scroll.contentSize)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14),
            .foregroundColor: next == .decision ? NSColor(white: 0.91, alpha: 1) : SheetSurface.secondary,
            .paragraphStyle: style
        ]
        body.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: attributes))
        body.setSelectedRange(NSRange(location: 0, length: 0))
        body.scrollToBeginningOfDocument(nil)
        submit.title = next == .waiting ? "请稍候…" : primary
        submit.isHidden = primary.isEmpty && next != .waiting
        submit.isEnabled = !primary.isEmpty
        submit.keyEquivalent = primary.isEmpty || next == .decision ? "" : "\r"
        cancel.title = secondary
        cancel.isHidden = secondary.isEmpty
        cancel.isEnabled = !secondary.isEmpty
        submit.needsDisplay = true
        cancel.needsDisplay = true
        panel.defaultButtonCell = primary.isEmpty || next == .decision ? nil : submit.cell as? NSButtonCell
    }

    private func focusInput() {
        guard let field, panel.sheetParent != nil else { return }
        panel.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.allowsUndo = false
        }
    }

    private func clearField() {
        guard let input = field else { return }
        field = nil
        input.action = nil
        input.target = nil
        input.currentEditor()?.string = ""
        input.stringValue = ""
        panel.makeFirstResponder(nil)
        panel.initialFirstResponder = nil
        input.removeFromSuperview()
    }

    @objc private func confirm() {
        switch mode {
        case .input:
            guard let input = field else { return }
            send(input.currentEditor()?.string ?? input.stringValue)
        case .decision:
            send("y", save: !remember.isHidden && remember.state == .on)
        case .failure:
            close()
        default: break
        }
    }

    @objc private func secondary() {
        if mode == .decision { send("n") }
        else { close() }
    }

    /// Switch modes before invoking client code, even if that code responds synchronously.
    private func send(_ value: String, save: Bool = false) {
        showWaiting("已提交，正在等待服务器响应。")
        rememberApproval = save
        onSubmit?(value)
    }

    private func close() {
        guard mode != .closed else { return }
        dismiss()
        onCancel?()
    }
}
