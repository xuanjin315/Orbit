// Generate the Orbit macOS icon set. No downloads or third-party image assets.
import CoreGraphics
import Foundation
import ImageIO

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".build/Orbit.iconset")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [r, g, b, a])!
}

func render(_ pixels: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                        bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: 512, y: 512)
    let small = pixels <= 64

    func radial(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ colors: [CGColor]) {
        let point = CGPoint(x: x, y: y)
        let gradient = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        ctx.drawRadialGradient(gradient, startCenter: point, startRadius: 0, endCenter: point,
                               endRadius: size, options: .drawsAfterEndLocation)
    }

    let tile = CGPath(roundedRect: CGRect(x: -412, y: -412, width: 824, height: 824),
                      cornerWidth: 182, cornerHeight: 182, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -scale * 12), blur: scale * 19, color: color(0,0,0,0.38))
    ctx.setFillColor(color(0.025,0.04,0.10))
    ctx.addPath(tile)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile)
    ctx.clip()
    radial(-124, 156, 676, [color(0.058,0.25,0.36), color(0.035,0.081,0.144), color(0.026,0.043,0.10)])
    ctx.addPath(tile)
    ctx.setLineWidth(5)
    ctx.setStrokeColor(color(0.7,0.92,1,0.25))
    ctx.strokePath()

    // The tilted ring is drawn in two passes to occlude the far arc.
    let angle = 0.505 as CGFloat
    let ring = CGRect(x: -361, y: -116, width: 722, height: 232)
    let aqua = color(0.26,0.99,0.92)
    func arc(front: Bool) {
        ctx.saveGState()
        ctx.rotate(by: angle)
        if front { ctx.clip(to: CGRect(x: -397, y: -200, width: 794, height: 205)) }
        if !front { ctx.setShadow(offset: .zero, blur: 18*scale, color: aqua.copy(alpha: 0.5)) }
        ctx.setStrokeColor(aqua)
        ctx.setLineWidth(small ? 46 : 30)
        ctx.strokeEllipse(in: ring)
        ctx.restoreGState()
    }
    arc(front: false)
    let planet = CGRect(x: -227, y: -227, width: 454, height: 454)
    ctx.saveGState()
    ctx.addEllipse(in: planet)
    ctx.clip()
    radial(-146, 178, 445, [color(0.65,1,1),color(0.07,0.65,0.94),color(0.12,0.32,0.88),color(0.085,0.11,0.5)])
    radial(63, -33, 272, [color(0.032,0.069,0.20,0.88),color(0.046,0.087,0.32,0.64),color(0.08,0.17,0.31,0)])
    if !small {
        ctx.rotate(by: -0.37)
        let gap: CGFloat = pixels > 192 ? 19 : 29
        for y in stride(from: -212 as CGFloat, through: 222, by: gap) {
            let width = sqrt(227*227 - y*y)
            for x in stride(from: -width, through: width, by: gap) {
                let z = sqrt(max(0, width*width - x*x))
                let size = gap * (0.16+z/1020)
                ctx.setFillColor(color(0.83,1,1,0.23+(y+222)/990))
                ctx.fillEllipse(in: CGRect(x: x-size/2, y: y - z*0.20-size/2, width: size, height: size))
            }
        }
    }
    ctx.restoreGState()
    ctx.setStrokeColor(color(0.5,0.95,1,0.6))
    ctx.setLineWidth(small ? 11 : 5)
    ctx.strokeEllipse(in: planet)
    arc(front: true)
    if !small {
        ctx.rotate(by: angle)
        ctx.setShadow(offset: .zero, blur: 35*scale, color: aqua)
        ctx.setFillColor(color(0.95,1,1))
        ctx.fillEllipse(in: CGRect(x: 287, y: -82, width: 66, height: 66))
    }
    return ctx.makeImage()!
}

for side in [16,32,128,256,512] {
    for factor in 1...2 {
        let name = "icon_\(side)x\(side)" + (factor == 2 ? "@2x" : "") + ".png"
        let location = root.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(location as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, render(side*factor), nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write \(name)") }
    }
}
