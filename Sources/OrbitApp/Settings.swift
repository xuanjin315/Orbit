import AppKit
import OrbitCore

@MainActor
enum Settings {
    static func edit(_ current: Profile?) -> Profile? {
        let box = NSAlert()
        box.messageText = "VPN 配置"
        box.informativeText = "请填写机构提供的 VPN 地址。下载页可用于检查更新和首次安装 Cisco，条款页用于检查政策变化。"
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 280))
        var fields = [NSTextField]()
        let entries: [(String, String?, String)] = [
            ("机构名称", current?.organization, "输入机构名称"),
            ("VPN 地址", current?.host, "vpn.example.org"),
            ("机构下载页或 Mac 安装包直链（可选）", current?.downloadPage, "https://example.org/downloads"),
            ("使用条款页（可选）", current?.policyPage, "https://example.org/policy")
        ]
        for (i, entry) in entries.enumerated() {
            let y = CGFloat(4 + (3-i)*69)
            let label = NSTextField(labelWithString: entry.0)
            label.frame = NSRect(x: 0, y: y+33, width: 420, height: 21)
            label.font = .systemFont(ofSize: 13, weight: .medium)
            let field = NSTextField(frame: NSRect(x: 0, y: y, width: 420, height: 27))
            field.font = .systemFont(ofSize: 14)
            field.placeholderString = entry.2
            field.stringValue = entry.1 ?? ""
            field.setAccessibilityLabel(entry.0)
            if let last = fields.last { last.nextKeyView = field }
            fields.append(field)
            form.addSubview(label)
            form.addSubview(field)
        }
        box.accessoryView = form
        box.addButton(withTitle: "保存")
        box.addButton(withTitle: "取消")
        box.window.initialFirstResponder = fields[0]
        while box.runModal() == .alertFirstButtonReturn {
            do {
                let p = try Profile(organization: fields[0].stringValue, host: fields[1].stringValue,
                                    downloadPage: fields[2].stringValue, policyPage: fields[3].stringValue)
                try p.save()
                return p
            } catch {
                box.informativeText = error.localizedDescription
            }
        }
        return nil
    }

    static func editConsent(_ profile: Profile, store: ConsentStore, changed: Bool) throws -> Bool {
        let enabled = store.enabled
        let alert = NSAlert()
        alert.messageText = "使用条款 · " + profile.organization
        alert.informativeText = (changed ? "政策页面或登录条款有变化，请重新核对。\n" : "")
            + (enabled ? "已授权为 \(profile.host) 自动确认下方原文。内容或格式不符时将转为手动确认。" :
               "自动确认已关闭。下次登录时，阅读机构条款并勾选「以后自动确认相同条款」即可开启。")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 150))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let input = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        input.isRichText = false
        input.isEditable = false
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.textContainerInset = NSSize(width: 7, height: 7)
        input.textContainer?.widthTracksTextView = true
        input.font = .systemFont(ofSize: 13)
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.string = store.text
        input.setAccessibilityLabel("条款正文")
        scroll.documentView = input
        if enabled { alert.accessoryView = scroll }
        alert.addButton(withTitle: "返回")
        if enabled { alert.addButton(withTitle: "关闭自动确认") }
        if profile.policyURL != nil { alert.addButton(withTitle: "查看政策") }
        let choice = alert.runModal()
        if enabled && choice == .alertSecondButtonReturn {
            try store.revoke()
            return true
        }
        if choice != .alertFirstButtonReturn, let url = profile.policyURL {
            NSWorkspace.shared.open(url)
        }
        return false
    }
}
