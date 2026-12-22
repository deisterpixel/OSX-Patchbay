// Draws the app icon: swift Tools/icon.swift <folder.iconset>
import AppKit

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw() {
    // 1024 grid with an 824 plate, as usual for macOS icons.
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    color(0x1F2023).setFill(); plate.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x36383F), ending: color(0x1A1B1E))!.draw(in: plate, angle: -90)

    let left: CGFloat = 285, right: CGFloat = 739, top: CGFloat = 662, bottom: CGFloat = 362
    func cable(_ from: CGFloat, _ to: CGFloat, _ paint: NSColor) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: left, y: from))
        path.curve(to: NSPoint(x: right, y: to), controlPoint1: NSPoint(x: 530, y: from), controlPoint2: NSPoint(x: 494, y: to))
        path.lineCapStyle = .round
        path.lineWidth = 92; color(0x25262A).setStroke(); path.stroke()   // gap at the crossing
        path.lineWidth = 56; paint.setStroke(); path.stroke()
    }
    func socket(_ x: CGFloat, _ y: CGFloat, _ paint: NSColor) {
        paint.setFill(); NSBezierPath(ovalIn: NSRect(x: x - 74, y: y - 74, width: 148, height: 148)).fill()
        color(0x1A1B1E).setFill(); NSBezierPath(ovalIn: NSRect(x: x - 34, y: y - 34, width: 68, height: 68)).fill()
    }
    let blue = color(0x9CC2FF), amber = color(0xF5A524)
    cable(bottom, top, blue); cable(top, bottom, amber)
    socket(left, bottom, blue); socket(right, top, blue)
    socket(left, top, amber); socket(right, bottom, amber)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let zoom = NSAffineTransform()
        zoom.scale(by: CGFloat(pixels) / 1024)
        zoom.concat()
        draw()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
