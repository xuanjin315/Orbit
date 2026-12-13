import AppKit

@MainActor final class SheetSurface: NSView {
    static let background = NSColor(srgbRed: 0.064, green: 0.089, blue: 0.127, alpha: 1)
    static let accent = NSColor(srgbRed: 0.353, green: 0.923, blue: 0.894, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.705, green: 0.779, blue: 0.855, alpha: 1)
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    func place(_ child: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        child.frame = NSRect(x: x, y: y, width: width, height: height)
        addSubview(child)
    }
    override func draw(_ dirtyRect: NSRect) {
        Self.background.setFill()
        dirtyRect.fill()
        NSColor(white: 1, alpha: 0.11).setFill()
        NSRect(x: 31, y: 83, width: bounds.width - 62, height: 1).fill()
    }
}

@MainActor final class SheetButton: NSButton {
    private let primary: Bool
    init(primary: Bool) {
        self.primary = primary
        super.init(frame: .zero)
        setButtonType(.momentaryChange)
        isBordered = false
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { nil }
    private var shape: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
    }
    override func drawFocusRingMask() { shape.fill() }
    override func draw(_ dirtyRect: NSRect) {
        let fill = primary ? SheetSurface.accent : NSColor(white: 1, alpha: 0.075)
        (isHighlighted || !isEnabled ? fill.withAlphaComponent(0.45) : fill).setFill()
        shape.fill()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .foregroundColor: primary ? SheetSurface.background : NSColor.white,
            .font: NSFont.systemFont(ofSize: 14, weight: primary ? .semibold : .medium),
            .paragraphStyle: style
        ])
        let height = ceil(text.size().height)
        text.draw(in: NSRect(x: 5, y: floor((bounds.height - height) / 2),
                             width: bounds.width - 10, height: height))
    }
}
