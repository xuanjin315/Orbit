import AppKit

/// View-only surface. The controller owns connection, version and policy state.
@MainActor final class Dashboard: NSView {
    static let size = NSSize(width: 700, height: 526)
    enum State { case unconfigured, checking, disconnected, connecting, connected, disconnecting, missing, unavailable }

    var onPrimary: (() -> Void)?
    var onProfile: (() -> Void)?
    var onCheck: (() -> Void)?
    var onDetails: (() -> Void)?
    var onTerms: (() -> Void)?

    private let sky = OrbitalArtwork()
    private let site = Dashboard.label(13, weight: .medium, color: Ink.accent)
    private let address = Dashboard.label(14, color: Ink.secondary, mono: true)
    private let profile = OrbitButton("配置", style: .secondary)
    private let statusText = Dashboard.label(35, weight: .semibold)
    private let statusNote = Dashboard.label(13, color: Ink.secondary)
    private let installedVersion = Dashboard.label(14, weight: .medium, mono: true)
    private let organizationVersion = Dashboard.label(14, weight: .medium, mono: true)
    private let summaryText = Dashboard.label(13, color: Ink.secondary)
    private let termsText = Dashboard.label(13, color: Ink.secondary)
    private let primary = OrbitButton("连接", style: .primary)
    private let check = OrbitButton("检查更新", style: .secondary)
    private let details = OrbitButton("查看详情", style: .link)
    private let terms = OrbitButton("设置", style: .secondary)
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    convenience init() {
        self.init(frame: NSRect(origin: .zero, size: Dashboard.size))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
        autoresizesSubviews = false
        place(sky, 0, 0, 700, 290)
        let title = Self.label(22, weight: .semibold)
        title.stringValue = "Orbit"
        place(title, 38, 40, 68, 30)
        place(site, 108, 47, 134, 21)
        profile.symbol = "gearshape"
        place(profile, 254, 40, 77, 30)
        place(statusText, 37, 93, 310, 48)
        address.lineBreakMode = .byTruncatingMiddle
        address.isSelectable = true
        place(address, 39, 148, 303, 22)
        place(primary, 39, 190, 179, 46)
        statusNote.maximumNumberOfLines = 2
        statusNote.cell?.usesSingleLineMode = false
        statusNote.cell?.wraps = true
        place(statusNote, 39, 243, 310, 41)

        let client = Self.label(17, weight: .semibold)
        client.stringValue = "Cisco Secure Client"
        place(client, 39, 317, 276, 25)
        place(check, 552, 311, 109, 35)
        place(details, 452, 311, 84, 35)
        let localCaption = Self.label(13, color: Ink.secondary)
        localCaption.stringValue = "已安装"
        place(localCaption, 39, 354, 52, 21)
        place(installedVersion, 97, 355, 164, 21)
        let organizationCaption = Self.label(13, color: Ink.secondary)
        organizationCaption.stringValue = "机构版本"
        place(organizationCaption, 271, 354, 68, 21)
        place(organizationVersion, 343, 355, 172, 21)
        place(summaryText, 39, 385, 622, 22)

        let termsTitle = Self.label(16, weight: .semibold)
        termsTitle.stringValue = "使用条款"
        place(termsTitle, 39, 449, 255, 25)
        place(termsText, 39, 479, 489, 24)
        place(terms, 552, 456, 109, 35)
        check.symbol = "arrow.clockwise"
        terms.symbol = "slider.horizontal.3"
        profile.target = self
        profile.action = #selector(profileAction)
        profile.setAccessibilityLabel("配置 VPN 服务器")
        primary.target = self
        primary.action = #selector(primaryAction)
        check.target = self
        check.action = #selector(checkAction)
        details.target = self
        details.action = #selector(detailsAction)
        terms.target = self
        terms.action = #selector(termsAction)
        terms.setAccessibilityLabel("设置 使用条款确认方式")
        details.setAccessibilityLabel("查看更新详情")
        profile.nextKeyView = primary
        primary.nextKeyView = check
        check.nextKeyView = details
        details.nextKeyView = terms
        terms.nextKeyView = profile
        setProfile(name: nil, host: nil)
        setConnection(.checking)
        setVersions(installed: nil, organization: nil, checking: false, summary: nil)
        setTerms(enabled: false, changed: false)
    }

    required init?(coder: NSCoder) { nil }

    func setProfile(name: String?, host: String?) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let host = host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        site.stringValue = name.isEmpty ? "VPN" : name
        site.toolTip = name.isEmpty ? nil : name
        address.stringValue = host.isEmpty ? "服务器未设置" : host
        address.toolTip = host.isEmpty ? nil : host
        // Provide the full value to assistive technologies even when the label is clipped.
        address.setAccessibilityValue(address.stringValue)
    }

    func setConnection(_ state: State, message: String? = nil) {
        let display: (String, String, String?, Bool)
        switch state {
        case .unconfigured:  display = ("未配置", "添加配置", "plus", true)
        case .checking:      display = ("检查中", "正在检查", nil, false)
        case .disconnected:  display = ("未连接", "连接", "power", true)
        case .connecting:    display = ("正在连接", "正在连接", nil, false)
        case .connected:     display = ("已连接", "断开连接", "power", true)
        case .disconnecting: display = ("正在断开", "正在断开", nil, false)
        case .missing:       display = ("未安装", "安装 Cisco", "arrow.down.app", true)
        case .unavailable:   display = ("暂不可用", "重试", "arrow.clockwise", true)
        }
        statusText.stringValue = display.0
        statusText.textColor = state == .connected ? Ink.accent : Ink.white
        primary.title = display.1
        primary.symbol = display.2
        primary.isEnabled = display.3
        primary.needsDisplay = true
        sky.connected = state == .connected
        statusNote.stringValue = message ?? ""
        statusNote.toolTip = message
    }

    func setVersions(installed: String?, organization: String?, checking: Bool, summary: String?) {
        installedVersion.stringValue = installed ?? "—"
        organizationVersion.stringValue = organization ?? "—"
        installedVersion.toolTip = installed
        organizationVersion.toolTip = organization
        summaryText.stringValue = summary ?? ""
        summaryText.toolTip = summary
        check.title = checking ? "检查中…" : "检查更新"
        check.symbol = checking ? nil : "arrow.clockwise"
        check.isEnabled = !checking
        check.needsDisplay = true
    }

    func setTerms(enabled: Bool, changed: Bool) {
        if changed {
            termsText.stringValue = "政策或登录提示需重新核对"
            termsText.textColor = Ink.warning
        } else {
            termsText.stringValue = enabled ? "自动确认已开启，仅限内容完全相同的提示" : "自动确认已关闭"
            termsText.textColor = enabled ? Ink.accent : Ink.secondary
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Ink.panel.setFill()
        dirtyRect.fill()
        Ink.line.setFill()
        NSRect(x: 39, y: 426, width: 622, height: 1).fill()
    }

    private static func label(_ size: CGFloat, weight: NSFont.Weight = .regular,
                              color: NSColor = Ink.white, mono: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        return field
    }

    private func place(_ child: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        child.frame = NSRect(x: x, y: y, width: w, height: h)
        addSubview(child)
    }

    @objc private func profileAction() { onProfile?() }
    @objc private func primaryAction() { onPrimary?() }
    @objc private func checkAction() { onCheck?() }
    @objc private func detailsAction() { onDetails?() }
    @objc private func termsAction() { onTerms?() }
}

private enum Ink {
    static let panel = NSColor(srgbRed: 0.064, green: 0.089, blue: 0.127, alpha: 1)
    static let white = NSColor(srgbRed: 0.937, green: 0.966, blue: 1, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.643, green: 0.718, blue: 0.798, alpha: 1)
    static let accent = NSColor(srgbRed: 0.353, green: 0.923, blue: 0.894, alpha: 1)
    static let warning = NSColor(srgbRed: 1, green: 0.769, blue: 0.48, alpha: 1)
    static let line = NSColor(white: 1, alpha: 0.1)
}

@MainActor private final class OrbitButton: NSButton {
    enum Style { case primary, secondary, link }
    let style: Style
    var symbol: String?
    private var hovering = false
    private var hoverArea: NSTrackingArea?

    init(_ text: String, style: Style) {
        self.style = style
        super.init(frame: .zero)
        setButtonType(.momentaryChange)
        title = text
        isBordered = false
        focusRingType = .exterior
        font = .systemFont(ofSize: style == .primary ? 15 : 13, weight: style == .primary ? .semibold : .medium)
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea = hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    private var shape: NSBezierPath {
        let radius: CGFloat = style == .primary ? 10 : 8
        return NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
    }
    override func drawFocusRingMask() { shape.fill() }
    override func draw(_ dirtyRect: NSRect) {
        let lit = isEnabled && hovering
        let pressed = isHighlighted && isEnabled
        let color: NSColor
        switch style {
        case .primary:
            let fill = Ink.accent.blended(withFraction: pressed ? 0.19 : (lit ? 0.15 : 0), of: pressed ? .black : .white) ?? Ink.accent
            (isEnabled ? fill : fill.withAlphaComponent(0.34)).setFill()
            shape.fill()
            color = NSColor(srgbRed: 0.025, green: 0.095, blue: 0.12, alpha: 1)
        case .secondary, .link:
            if style == .secondary || lit {
                NSColor(white: 1, alpha: pressed ? 0.04 : (lit ? 0.119 : 0.065)).setFill()
                shape.fill()
            }
            color = isEnabled ? (style == .link ? Ink.accent : Ink.white) : Ink.secondary
        }
        guard let font = font else { return }
        let text = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        let icon = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        let span: CGFloat = icon == nil ? 0 : (style == .primary ? 25 : 21)
        let x = floor((bounds.width - size.width - span) / 2)
        if let icon = icon {
            let side: CGFloat = style == .primary ? 17 : 14
            let target = NSRect(x: x, y: floor((bounds.height - side) / 2), width: side, height: side)
            let config = NSImage.SymbolConfiguration(pointSize: side, weight: .medium)
                .applying(.init(hierarchicalColor: color))
            let tinted = icon.withSymbolConfiguration(config) ?? icon
            let ratio = min(target.width / tinted.size.width, target.height / tinted.size.height)
            let actual = NSSize(width: tinted.size.width * ratio, height: tinted.size.height * ratio)
            tinted.draw(in: NSRect(x: target.midX - actual.width/2, y: target.midY - actual.height/2,
                                   width: actual.width, height: actual.height), from: .zero, operation: .sourceOver,
                        fraction: 1, respectFlipped: true, hints: nil)
        }
        text.draw(at: NSPoint(x: x + span, y: floor((bounds.height - size.height)/2)))
    }
}
