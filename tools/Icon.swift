import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(px) / 128, y: CGFloat(px) / 128)
        let card = NSBezierPath(roundedRect: NSRect(x: 6, y: 6, width: 116, height: 116),
                                xRadius: 27, yRadius: 27)
        NSGradient(starting: NSColor(red: 0.17, green: 0.20, blue: 0.21, alpha: 1),
                   ending: NSColor(red: 0.06, green: 0.08, blue: 0.10, alpha: 1))?.draw(in: card, angle: 315)
        for (radius, finish, color): (CGFloat, CGFloat, NSColor) in [
            (39, -210, NSColor(red: 0.30, green: 0.92, blue: 0.50, alpha: 1)),
            (23, -125, NSColor(red: 0.62, green: 0.95, blue: 0.59, alpha: 1))] {
            let track = NSBezierPath(ovalIn: NSRect(x: 64-radius, y: 64-radius,
                                                    width: radius*2, height: radius*2))
            NSColor.white.withAlphaComponent(0.13).setStroke()
            track.lineWidth = 8
            track.stroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 64, y: 64), radius: radius, startAngle: 90,
                          endAngle: finish, clockwise: true)
            arc.lineWidth = 8
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
        }
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(base)x\(base)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    }
}
