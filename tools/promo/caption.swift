// Usage: swift caption.swift "<text>" out.png [fontSize]
// Renders a caption as a transparent 1080-wide PNG of white Google Sans text
// (the app's bundled OFL copy, which covers Khmer). ffmpeg here has no
// drawtext, and CoreText shapes Khmer right.
import AppKit

let args = CommandLine.arguments
let text = args[1], out = args[2]
let size = args.count > 3 ? CGFloat(Double(args[3])!) : 64
let fontURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .appendingPathComponent("../../AkkharaKit/Fonts/GoogleSans-Regular.ttf").standardized
CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
guard let font = NSFont(name: "GoogleSans-Regular", size: size) else { fatalError("Google Sans not found at \(fontURL.path)") }
// Each line is drawn on its own (break lines with \n): in a multi-line block the
// text system marks Khmer word breaks with a zero-width glyph Google Sans lacks,
// which shows as a box.
let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
let lines = text.components(separatedBy: "\n").map { NSAttributedString(string: $0, attributes: attrs) }
let lineHeight = ceil(font.ascender - font.descender + font.leading) * 1.25

let width: CGFloat = 1080, pad: CGFloat = 30
let h = ceil(lineHeight * CGFloat(lines.count)) + 2 * pad
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(h), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
for (i, line) in lines.enumerated() {
    let y = h - pad - lineHeight * CGFloat(i + 1) + (lineHeight - (font.ascender - font.descender)) / 2
    line.draw(at: NSPoint(x: (width - line.size().width) / 2, y: y))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
