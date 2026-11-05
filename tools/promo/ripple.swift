// Usage: swift ripple.swift  -> out/ripple/r00.png ... r11.png
// A 160x160 touch ripple: a soft white dot that fades and a ring that grows.
import AppKit

try? FileManager.default.createDirectory(atPath: "out/ripple", withIntermediateDirectories: true)
let size = 160, frames = 12
for f in 0..<frames {
    let p = CGFloat(f) / CGFloat(frames - 1)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = CGFloat(size) / 2
    let dot = 26 * (1 - 0.35 * p)
    NSColor(red: 0.12, green: 0.42, blue: 1, alpha: 0.5 * (1 - p)).setFill()
    NSBezierPath(ovalIn: NSRect(x: c - dot, y: c - dot, width: dot * 2, height: dot * 2)).fill()
    let r = 24 + 50 * p
    let ring = NSBezierPath(ovalIn: NSRect(x: c - r, y: c - r, width: r * 2, height: r * 2))
    ring.lineWidth = 5 * (1 - 0.5 * p)
    NSColor(red: 0.12, green: 0.42, blue: 1, alpha: 0.9 * (1 - p)).setStroke()
    ring.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "out/ripple/r%02d.png", f)))
}
