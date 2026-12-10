// Renders docs/img/og.png, the 1200×630 social preview, from docs/img/popup.jpg.
// Usage: swift scripts/render-og.swift
import AppKit

let W: CGFloat = 1200, H: CGFloat = 630
let image = NSImage(size: NSSize(width: W, height: H))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let bg = NSColor(red: 0.035, green: 0.035, blue: 0.043, alpha: 1)

// Near-black background with a pink glow top right and a violet one bottom left.
bg.setFill()
NSRect(x: 0, y: 0, width: W, height: H).fill()
func glow(_ color: NSColor, _ center: CGPoint, _ radius: CGFloat) {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color.cgColor, NSColor.clear.cgColor] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}
glow(NSColor(red: 1.0, green: 0.36, blue: 0.67, alpha: 0.40), CGPoint(x: 980, y: 640), 700)
glow(NSColor(red: 0.55, green: 0.42, blue: 1.0, alpha: 0.16), CGPoint(x: 60, y: 120), 520)

// The menu bar glyph: three bars leaning right, then a gauge.
let pink = NSColor(red: 1.0, green: 0.36, blue: 0.67, alpha: 1)
let unit: CGFloat = 3.2, gx: CGFloat = 72, gy: CGFloat = H - 112
pink.setFill()
for i in 0..<3 {
    let x = gx + CGFloat(i) * 5 * unit
    let p = NSBezierPath()
    p.move(to: NSPoint(x: x, y: gy)); p.line(to: NSPoint(x: x + 3 * unit, y: gy))
    p.line(to: NSPoint(x: x + 6.5 * unit, y: gy + 12 * unit)); p.line(to: NSPoint(x: x + 3.5 * unit, y: gy + 12 * unit))
    p.close(); p.fill()
}

/// Draws text whose top edge sits at `top` (measured from the bottom, as AppKit does).
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ x: CGFloat, _ top: CGFloat, width: CGFloat = 640) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    let style = NSMutableParagraphStyle(); style.lineHeightMultiple = 0.92
    let string = NSAttributedString(string: s, attributes: [.font: rounded, .foregroundColor: color, .paragraphStyle: style, .kern: -size * 0.02])
    let height = ceil(string.boundingRect(with: NSSize(width: width, height: 1000), options: .usesLineFragmentOrigin).height)
    string.draw(in: NSRect(x: x, y: top - height, width: width, height: height))
}
let ink = NSColor(red: 0.96, green: 0.95, blue: 0.97, alpha: 1)
let muted = NSColor(red: 0.66, green: 0.64, blue: 0.68, alpha: 1)
text("Meili Status", 32, .semibold, ink, gx + 13 * unit + 22, H - 70)
text("Know the bill\nbefore it lands.", 70, .heavy, ink, 68, H - 180, width: 740)

// The popup, fading at the bottom.
if let popup = NSImage(contentsOfFile: "docs/img/popup.jpg") {
    let w: CGFloat = 380, h = w * popup.size.height / popup.size.width
    ctx.saveGState()
    ctx.translateBy(x: 780, y: H - 40)
    let rect = NSRect(x: 0, y: -h, width: w, height: h)
    let path = NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18)
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 60, color: NSColor.black.withAlphaComponent(0.8).cgColor)
    NSColor.black.setFill(); path.fill()
    ctx.setShadow(offset: .zero, blur: 0)
    path.addClip()
    popup.draw(in: rect)
    ctx.restoreGState()
}
let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [bg.cgColor, bg.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 170), options: [])
text("Meilisearch Cloud cost, usage and instance health\nin your Mac's menu bar, across every account.", 25, .regular, muted, 72, H - 380)
text("Free · macOS 14+ · Unofficial, not affiliated with Meilisearch", 18, .medium, NSColor(red: 0.43, green: 0.41, blue: 0.45, alpha: 1), 72, 78)

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "docs/img/og.png"))
print("wrote docs/img/og.png \(rep.pixelsWide)x\(rep.pixelsHigh)")
