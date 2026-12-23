// Draws the InterLude app icon: the app's four-bar meter with one beat muted, on its dark ground and Aurora glow.
// Writes Resources/AppIcon.icns, and Web/icon.png and Web/touch-icon.png for a phone's Home Screen.
// Run from the repository root: swift scripts/make-icon.swift
import AppKit

let colourSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func colour(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let red = CGFloat(hex >> 16 & 255) / 255, green = CGFloat(hex >> 8 & 255) / 255, blue = CGFloat(hex & 255) / 255
    return CGColor(colorSpace: colourSpace, components: [red, green, blue, alpha])!
}

/// A glow that fades smoothly to nothing at `radius`.
func glow(_ ctx: CGContext, _ hex: Int, _ alpha: CGFloat, at centre: CGPoint, radius: CGFloat) {
    let stops: [CGColor] = (0...16).map { i in
        let t = CGFloat(i) / 16
        let fade: CGFloat = (1 - t) * (1 - t) * (1 + 2 * t)
        return colour(hex, alpha * fade)
    }
    let gradient = CGGradient(colorsSpace: colourSpace, colors: stops as CFArray, locations: nil)!
    ctx.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
}

/// The artwork, edge to edge in a 1024-unit square. The colours are those of Web/app.css in the dark.
func drawArtwork(_ ctx: CGContext) {
    ctx.setFillColor(colour(0x0a0a0f))
    ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    glow(ctx, 0x8b00ff, 0.62, at: CGPoint(x: 560, y: 1060), radius: 940)
    glow(ctx, 0x0080ff, 0.34, at: CGPoint(x: 40, y: 860), radius: 720)
    let heights: [CGFloat] = [350, 580, 132, 450], width: CGFloat = 132, pitch: CGFloat = 190
    for (i, height) in heights.enumerated() {
        let x = 512 + (CGFloat(i) - 1.5) * pitch
        let bar = CGRect(x: x - width / 2, y: 512 - height / 2, width: width, height: height)
        ctx.setFillColor(i == 2 ? colour(0xff1493) : colour(0x5fe3d8))   // the muted beat is pink, as in the app
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
        ctx.fillPath()
    }
}

/// A PNG of the icon, `side` pixels square.
///
/// - Parameters:
///   - side: The width and height [px].
///   - macOS: True for a rounded body with a margin and shadow. False for edge to edge with no alpha channel, as
///     phones cut their own corners.
func png(side: Int, macOS: Bool) -> Data {
    let alpha: CGImageAlphaInfo = macOS ? .premultipliedLast : .noneSkipLast
    let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: colourSpace,
                        bitmapInfo: alpha.rawValue)!
    let scale = CGFloat(side) / 1024
    ctx.scaleBy(x: scale, y: scale)
    if macOS {
        // macOS icon grid: 824 pt body centred in 1024, with a soft shadow. Shadows ignore the scale, so apply it here.
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 28 * scale, color: colour(0, 0.35))
        ctx.addPath(path); ctx.setFillColor(colour(0x0a0a0f)); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path); ctx.clip()
        ctx.translateBy(x: 100, y: 100)
        ctx.scaleBy(x: 824.0 / 1024, y: 824.0 / 1024)
    }
    drawArtwork(ctx)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! png(side: base, macOS: true).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! png(side: base * 2, macOS: true).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! iconutil.run(); iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
try! png(side: 512, macOS: false).write(to: URL(fileURLWithPath: "Web/icon.png"))
try! png(side: 180, macOS: false).write(to: URL(fileURLWithPath: "Web/touch-icon.png"))
print("wrote Resources/AppIcon.icns, Web/icon.png and Web/touch-icon.png")
