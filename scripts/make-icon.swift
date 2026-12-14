// Draws the temporary ashTerm icon and writes every size the app needs.
// Usage: swift scripts/make-icon.swift   (from the repository root)
//
// A dark tile with a glowing ember prompt `›_`: a terminal, and "ash" — what is left of a fire.
import AppKit

let canvas: CGFloat = 1024

func drawIcon(in context: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255,
                                                 CGFloat(hex & 0xFF) / 255, alpha])!
    }

    // macOS icon grid: an 824 pt tile centred on the 1024 canvas, corner radius ≈ 185.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the tile.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.45))
    context.addPath(shape)
    context.setFillColor(color(0x17191D))
    context.fillPath()
    context.restoreGState()

    // Charcoal gradient body.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let body = CGGradient(colorsSpace: space, colors: [color(0x2B2F36), color(0x121417)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(body, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // Warm glow rising from the prompt, like embers under ash.
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFF7A1A, 0.38), color(0xFF7A1A, 0)] as CFArray,
                          locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: CGPoint(x: 470, y: 470), startRadius: 0,
                               endCenter: CGPoint(x: 470, y: 470), endRadius: 430, options: [])

    // Title bar with three dots: reads as a window at small sizes.
    context.setFillColor(color(0xFFFFFF, 0.06))
    context.fill(CGRect(x: 100, y: 800, width: 824, height: 124))
    for (index, hex) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        context.setFillColor(color(UInt32(hex), 0.9))
        context.fillEllipse(in: CGRect(x: 190 + CGFloat(index) * 62, y: 840, width: 40, height: 40))
    }
    context.restoreGState()

    // Ember gradient for the glyphs.
    let ember = CGGradient(colorsSpace: space, colors: [color(0xFFD27A), color(0xFF8A2A), color(0xE2481C)] as CFArray,
                           locations: [0, 0.55, 1])!
    func fillWithEmber(_ path: CGPath) {
        context.saveGState()
        context.setShadow(offset: .zero, blur: 40, color: color(0xFF6A10, 0.8))
        context.addPath(path)
        context.setFillColor(color(0xFF8A2A))
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(path)
        context.clip()
        let box = path.boundingBox
        context.drawLinearGradient(ember, start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY),
                                   options: [])
        context.restoreGState()
    }

    // Chevron `›`.
    let chevron = CGMutablePath()
    chevron.move(to: CGPoint(x: 250, y: 650))
    chevron.addLine(to: CGPoint(x: 470, y: 470))
    chevron.addLine(to: CGPoint(x: 250, y: 290))
    let chevronShape = chevron.copy(strokingWithWidth: 92, lineCap: .round, lineJoin: .round, miterLimit: 10)
    fillWithEmber(chevronShape)

    // Cursor `_`.
    let cursor = CGPath(roundedRect: CGRect(x: 530, y: 270, width: 250, height: 84), cornerWidth: 42, cornerHeight: 42,
                        transform: nil)
    fillWithEmber(cursor)

    // Two sparks drifting up: the agents.
    for (center, radius, alpha) in [(CGPoint(x: 720, y: 600), CGFloat(26), CGFloat(0.95)),
                                    (CGPoint(x: 800, y: 700), CGFloat(15), CGFloat(0.7))] {
        context.saveGState()
        context.setShadow(offset: .zero, blur: 24, color: color(0xFFB040, alpha))
        context.setFillColor(color(0xFFC766, alpha))
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.restoreGState()
    }
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    let context = graphics.cgContext
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    drawIcon(in: context)
    graphics.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let appIconSet = root.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: appIconSet, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let data = render(size: points * scale)
        try data.write(to: appIconSet.appendingPathComponent(name))
        try data.write(to: iconset.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: appIconSet.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys])
    .write(to: root.appendingPathComponent("Resources/Assets.xcassets/Contents.json"))

// .icns for the SwiftPM build (scripts/build-app.sh), which has no asset catalog compiler.
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Resources/AppIcon.icns, Resources/Assets.xcassets" : "iconutil failed")
