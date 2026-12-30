// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Draws the app icon: a speech bubble shaped like a house, with a keyhole. Usage: icon OUT.iconset
import AppKit
func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); let c = NSGraphicsContext.current!.cgContext; c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor); NSColor(srgbRed: 0.05, green: 0.42, blue: 0.4, alpha: 1).setFill(); tile.fill(); c.restoreGState()
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.58, blue: 0.54, alpha: 1), ending: NSColor(srgbRed: 0.03, green: 0.33, blue: 0.33, alpha: 1))!.draw(in: tile, angle: -90)
    let p = NSBezierPath(); p.lineJoinStyle = .round; p.lineWidth = 60
    p.move(to: NSPoint(x: 512, y: 745)); p.line(to: NSPoint(x: 735, y: 565)); p.line(to: NSPoint(x: 735, y: 360)); p.line(to: NSPoint(x: 470, y: 360)); p.line(to: NSPoint(x: 350, y: 255)); p.line(to: NSPoint(x: 350, y: 360)); p.line(to: NSPoint(x: 289, y: 360)); p.line(to: NSPoint(x: 289, y: 565)); p.close()
    NSColor.white.setFill(); NSColor.white.setStroke(); p.fill(); p.stroke()
    NSColor(srgbRed: 0.04, green: 0.42, blue: 0.40, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: 457, y: 500, width: 110, height: 110)).fill()
    let k = NSBezierPath(); k.move(to: NSPoint(x: 492, y: 530)); k.line(to: NSPoint(x: 532, y: 530)); k.line(to: NSPoint(x: 556, y: 410)); k.line(to: NSPoint(x: 468, y: 410)); k.close(); k.fill()
    NSGraphicsContext.restoreGraphicsState(); return r.representation(using: .png, properties: [:])!
}
let out = URL(fileURLWithPath: CommandLine.arguments[1]); try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] { for k in [1, 2] { try! draw(s * k).write(to: out.appendingPathComponent("icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
