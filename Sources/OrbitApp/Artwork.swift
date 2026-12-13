import AppKit
import QuartzCore
import simd

/// The orbital trails run on the compositor. The sphere itself redraws only
/// during a gesture, a short surface ripple, or the decaying spin after release.
@MainActor final class OrbitalArtwork: NSView {
    var connected = false {
        didSet {
            guard connected != oldValue else { return }
            needsDisplay = true
            refreshTrails()
        }
    }
    private var trails = [CALayer]()
    private let center = CGPoint(x: 510, y: 147)
    private let radius: CGFloat = 105
    private let paths = [
        Orbit(a: 185, b: 47, tilt: -0.43, phase: 0.42),
        Orbit(a: 153, b: 61, tilt: 0.69, phase: 2.47)
    ]
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var attitude = simd_quatf(real: 1, imag: .zero)
    private var velocity = SIMD3<Float>.zero
    private var previousPoint: CGPoint?
    private var previousTime: TimeInterval = 0
    private var previousTick: TimeInterval = 0
    private var pulse: (origin: SIMD3<Float>, start: TimeInterval)?
    private var driver: Timer?
    private var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private var sphereBounds: CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    // Outside the actual disk AppKit can move the window and hit other controls.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        let local = convert(point, from: superview)
        return hypot(local.x - center.x, local.y - center.y) <= radius ? self : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor = previousPoint == nil ? NSCursor.openHand : NSCursor.closedHand
        // Cursor rectangles are axis-aligned. Use narrow strips to approximate the disk.
        let height = radius / 9
        for row in -9..<9 {
            let y = (CGFloat(row) + 0.5) * height
            let half = sqrt(radius * radius - y * y)
            addCursorRect(NSRect(x: center.x - half, y: center.y + y - height / 2,
                                 width: 2 * half, height: height), cursor: cursor)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let x = Float((p.x - center.x) / radius), y = Float((p.y - center.y) / radius)
        guard x*x + y*y <= 1.0001 else { return }
        previousPoint = p
        previousTime = event.timestamp
        velocity = .zero
        window?.invalidateCursorRects(for: self)
        guard !reduced else { return }
        let spot = SIMD3(x, y, sqrt(max(0, 1-x*x-y*y)))
        pulse = (attitude.inverse.act(spot), CACurrentMediaTime())
        startDriver()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let old = previousPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        let delta = SIMD3(Float(old.y-p.y), Float(p.x-old.x), 0) / Float(radius)
        let dt = Float(max(0.003, event.timestamp - previousTime))
        previousTime = event.timestamp
        previousPoint = p
        rotate(by: delta)
        let blend = 1 - exp(-dt * 26)
        velocity += (delta / dt - velocity) * blend
        let speed = simd_length(velocity)
        if speed > 6 { velocity *= 6 / speed }
    }

    override func mouseUp(with event: NSEvent) {
        previousPoint = nil
        window?.invalidateCursorRects(for: self)
        if reduced || event.timestamp - previousTime > 0.11 { velocity = .zero }
        if simd_length_squared(velocity) > 0.001 { startDriver() }
    }

    private func rotate(by delta: SIMD3<Float>) {
        let angle = simd_length(delta)
        guard angle > 0 else { return }
        let spin = simd_quatf(angle: angle, axis: delta / angle)
        attitude = simd_normalize(spin * attitude)
        setNeedsDisplay(sphereBounds.insetBy(dx: -1, dy: -1))
    }

    private func startDriver() {
        guard driver == nil, !reduced, window != nil else { return }
        previousTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 45, target: WeakTick(self),
                          selector: #selector(WeakTick.frame(_:)), userInfo: nil, repeats: true)
        driver = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @MainActor private final class WeakTick: NSObject {
        weak var view: OrbitalArtwork?
        init(_ view: OrbitalArtwork) { self.view = view }
        @objc func frame(_ timer: Timer) {
            guard let view = view else { timer.invalidate(); return }
            view.advance()
        }
    }

    private func advance() {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.06, now - previousTick))
        previousTick = now
        if let current = pulse {
            if now - current.start >= 1.17 { pulse = nil }
            setNeedsDisplay(sphereBounds.insetBy(dx: -1, dy: -1))
        }
        let spinning = previousPoint == nil && simd_length_squared(velocity) > 0.001
        if spinning {
            rotate(by: velocity * dt)
            velocity *= exp(-4.15 * dt)
        } else if pulse == nil {
            driver?.invalidate()
            driver = nil
        }
    }

    private func stopMotion() {
        driver?.invalidate()
        driver = nil
        pulse = nil
        previousPoint = nil
        velocity = .zero
        setNeedsDisplay(sphereBounds.insetBy(dx: -1, dy: -1))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refreshTrails),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopMotion() }
        refreshTrails()
    }

    @objc private func refreshTrails() {
        trails.forEach { $0.removeFromSuperlayer() }
        trails.removeAll()
        guard window != nil, let layer = layer else { return }
        reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduced { stopMotion() }
        for (idx, orbit) in paths.enumerated() {
            let duration: CFTimeInterval = idx == 0 ? 15 : 23
            let tone = idx == 0 ? primary : secondary
            let tail = CAReplicatorLayer()
            tail.frame = bounds
            tail.instanceCount = reduced ? 1 : 17
            tail.instanceDelay = 0.042
            tail.instanceAlphaOffset = -0.06
            let particle = CALayer()
            let side: CGFloat = idx == 0 ? 4.1 : 3.0
            particle.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            particle.position = orbit.point(0, center)
            particle.cornerRadius = side/2
            particle.backgroundColor = tone.cgColor
            particle.shadowColor = tone.cgColor
            particle.shadowOffset = .zero
            particle.shadowOpacity = 1
            particle.shadowRadius = 3
            if !reduced {
                let motion = CAKeyframeAnimation(keyPath: "position")
                motion.path = orbit.curve(center)
                motion.calculationMode = .paced
                motion.repeatCount = .infinity
                motion.duration = duration
                motion.beginTime = CACurrentMediaTime() - 0.9
                particle.add(motion, forKey: "motion")
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.7
                fade.toValue = 1
                fade.autoreverses = true
                fade.duration = 1.75
                fade.repeatCount = .infinity
                particle.add(fade, forKey: "light")
            }
            tail.addSublayer(particle)
            layer.addSublayer(tail)
            trails.append(tail)
        }
    }

    private var primary: NSColor {
        connected ? NSColor(srgbRed: 0.24, green: 1, blue: 0.74, alpha: 1)
                  : NSColor(srgbRed: 0.26, green: 0.95, blue: 1, alpha: 1)
    }
    private var secondary: NSColor {
        connected ? NSColor(srgbRed: 0.11, green: 0.75, blue: 1, alpha: 1)
                  : NSColor(srgbRed: 0.27, green: 0.47, blue: 1, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let background = NSColor(srgbRed: 0.034, green: 0.056, blue: 0.095, alpha: 1)
        background.setFill()
        bounds.fill()
        func glow(_ position: CGPoint, _ size: CGFloat, _ tint: NSColor, _ strength: CGFloat) {
            let colors = [tint.withAlphaComponent(strength).cgColor, tint.withAlphaComponent(0).cgColor]
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                            colors: colors as CFArray, locations: [0, 1]) else { return }
            context.drawRadialGradient(gradient, startCenter: position, startRadius: 0,
                                       endCenter: position, endRadius: size, options: [])
        }
        glow(CGPoint(x: 420, y: 40), 410, secondary, 0.115)
        glow(center, 241, primary, 0.115)
        var random = StableNoise()
        for _ in 0..<260 {
            let position = CGPoint(x: 237 + 460 * random.next(), y: random.next() * bounds.height)
            let size = 0.42 + pow(random.next(), 3)*1.3
            let alpha = min(1, (position.x - 237)/150) * (0.13+random.next()*0.57)
            primary.withAlphaComponent(alpha).setFill()
            context.fillEllipse(in: CGRect(x: position.x, y: position.y, width: size, height: size))
        }

        for (i, orbit) in paths.enumerated() {
            let tone = i == 0 ? primary : secondary
            stroke(orbit.curve(center), in: context, tint: tone, alpha: 0.36, width: 0.64)
        }
        let circle = CGRect(x: center.x-radius, y: center.y-radius, width: 2*radius, height: 2*radius)
        glow(center, 139, primary, 0.51)
        background.withAlphaComponent(0.98).setFill()
        context.fillEllipse(in: circle)
        context.saveGState()
        context.addEllipse(in: circle)
        context.clip()
        glow(CGPoint(x: center.x-79, y: center.y-79), 200, primary, 0.34)
        glow(CGPoint(x: center.x+52, y: center.y+84), 166, secondary, 0.48)
        glow(CGPoint(x: center.x+19, y: center.y-10), 98, background, 0.64)
        drawSphere(in: context)
        context.restoreGState()
        let rim = CGPath(ellipseIn: circle, transform: nil)
        stroke(rim, in: context, tint: primary, alpha: 0.42, width: 0.67)

        for (i, orbit) in paths.enumerated() {
            let tone = i == 0 ? primary : secondary
            let front = orbit.curve(center, start: -orbit.phase, span: .pi)
            stroke(front, in: context, tint: tone, alpha: 0.09, width: 4)
            stroke(front, in: context, tint: tone, alpha: 0.91, width: 0.95)
            let point = orbit.point(0, center)
            glow(point, 11, tone, 0.40)
            NSColor.white.withAlphaComponent(0.92).setFill()
            context.fillEllipse(in: CGRect(x: point.x-1.8, y: point.y-1.8, width: 3.6, height: 3.6))
        }
    }

    private func stroke(_ path: CGPath, in ctx: CGContext, tint: NSColor, alpha: CGFloat, width: CGFloat) {
        ctx.setLineWidth(width)
        ctx.setStrokeColor(tint.withAlphaComponent(alpha).cgColor)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private struct Particle {
        let position: SIMD3<Float>
        let luminance: Float
    }

    /// Bind the density pattern to the 3D model so it moves with the user's hand.
    private static let mesh = makeMesh()

    private static func makeMesh() -> [Particle] {
        let rows = 88
        let tilt = Float(-0.37), pitch = Float(0.36)
        let ct = cos(tilt), st = sin(tilt), cp = cos(pitch), sp = sin(pitch)
        var cloud = [Particle]()
        cloud.reserveCapacity(10_000)
        for row in 0..<rows {
            let latitude = Float.pi * ((Float(row) + 0.5) / Float(rows) - 0.5)
            let latCos = cos(latitude), latSin = sin(latitude)
            let count = max(1, Int(2*Float(rows)*latCos))
            for column in 0..<count {
                let longitude = (Float(column)+0.5) * 2 * .pi / Float(count)
                let x = latCos * sin(longitude), z = latCos * cos(longitude)
                let y = latSin*cp - z*sp
                let a = sin(7*x-3*y+1.35*sin(5*y+z))
                let b = sin(4*z+9*y+2.3*cos(6*x+y))
                let waves = a + b
                let band = min(1, max(0, 0.33 + waves*0.46))
                let position = SIMD3(x*ct - y*st, y*ct + x*st, latSin*sp + z*cp)
                cloud.append(Particle(position: position, luminance: 0.21 + 0.66*band))
            }
        }
        return cloud
    }

    private func drawSphere(in ctx: CGContext) {
        let hue = [secondary, primary, NSColor(srgbRed: 0.81, green: 1, blue: 1, alpha: 1)]
        let groups = (0..<24).map { _ in CGMutablePath() }
        let rotation = simd_float3x3(attitude)
        // An expanding spherical cap: equal dot products have equal geodesic distance.
        let progress = Float(min(1, max(0, (CACurrentMediaTime() - (pulse?.start ?? 0)) / 1.17)))
        let angle = 0.04 + progress * (3.0 - 0.95 * progress)
        let front = cos(angle), wake = cos(angle * 0.73)
        let thickness = 0.01 + 0.14 * sin(angle)
        let strength = min(1, (1 - progress) * 1.75)
        for particle in Self.mesh {
            let p = rotation * particle.position
            guard p.z > 0 else { continue }
            var wave: Float = 0
            if let current = pulse {
                let cosine = simd_dot(particle.position, current.origin)
                let crest = max(0, 1 - abs(cosine - front) / thickness)
                let trail = max(0, 1 - abs(cosine - wake) / thickness)
                wave = (crest * crest + 0.4 * trail * trail) * strength
            }
            let rim = (1-p.z) * (1-p.z)
            let light = max(0, -0.54*p.x - 0.8*p.y)
            let luminance = (particle.luminance + rim*0.6) * (0.68 + 0.66*light)
            let brightness = min(1, luminance + 1.25*wave)
            let color = wave > 0.21 ? 2 : (p.y-0.16*p.x > 0.3 ? 0 : ((light>0.56 && brightness>0.6) ? 2 : 1))
            let size = CGFloat((0.55 + brightness*1.34 + wave*1.05) * (0.6+0.4*p.z))
            let bin = color*8 + Int(brightness*7)
            let x = center.x+radius*CGFloat(p.x), y = center.y+radius*CGFloat(p.y)
            groups[bin].addEllipse(in: CGRect(x: x-size/2, y: y-size/2, width: size, height: size))
        }
        for (idx, group) in groups.enumerated() {
            ctx.setFillColor(hue[idx/8].withAlphaComponent(0.17 + 0.11*CGFloat(idx%8)).cgColor)
            ctx.addPath(group)
            ctx.fillPath()
        }
    }

    private struct Orbit {
        let a, b, tilt, phase: CGFloat
        func point(_ t: CGFloat, _ center: CGPoint) -> CGPoint {
            let x = a*cos(t+phase), y = b*sin(t+phase)
            return CGPoint(x: center.x+x*cos(tilt)-y*sin(tilt), y: center.y+x*sin(tilt)+y*cos(tilt))
        }
        func curve(_ center: CGPoint, start: CGFloat = 0, span: CGFloat = .pi*2) -> CGPath {
            let path = CGMutablePath()
            path.move(to: point(start, center))
            for i in 1...220 { path.addLine(to: point(start + span*CGFloat(i)/220, center)) }
            return path
        }
    }
    private struct StableNoise {
        var state: UInt32 = 21540
        mutating func next() -> CGFloat {
            state = state &* 1664525 &+ 1013904223
            return CGFloat(state)/CGFloat(UInt32.max)
        }
    }
}
