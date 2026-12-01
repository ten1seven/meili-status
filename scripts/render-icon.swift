import AppKit

// Renders the app icon at 1024x1024 following the macOS icon grid:
// an 824pt rounded square centered on the canvas, with a soft shadow.
let canvas: CGFloat = 1024
let out = CommandLine.arguments[1]

guard let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("no context")
}
ctx.setAllowsAntialiasing(true)
ctx.interpolationQuality = .high

let tile: CGFloat = 824
let origin = (canvas - tile) / 2
let tileRect = CGRect(x: origin, y: origin, width: tile, height: tile)
let radius = tile * 0.2237
let tilePath = CGPath(roundedRect: tileRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: CGColor(gray: 0, alpha: 0.45))
ctx.addPath(tilePath)
ctx.setFillColor(CGColor(gray: 0.05, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Background gradient (deep charcoal to near-black)
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let colors = [CGColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1), CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: canvas / 2, y: tileRect.maxY), end: CGPoint(x: canvas / 2, y: tileRect.minY), options: [])

// Soft pink glow in the upper right, echoing the menu
let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                      colors: [CGColor(red: 1.0, green: 0.36, blue: 0.67, alpha: 0.30), CGColor(red: 1.0, green: 0.36, blue: 0.67, alpha: 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: tileRect.maxX - 120, y: tileRect.maxY - 120), startRadius: 0,
                       endCenter: CGPoint(x: tileRect.maxX - 120, y: tileRect.maxY - 120), endRadius: 620, options: [])

// Inner highlight edge
ctx.addPath(CGPath(roundedRect: tileRect.insetBy(dx: 3, dy: 3), cornerWidth: radius - 3, cornerHeight: radius - 3, transform: nil))
ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.07))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

// Three white bars leaning right (the menu bar glyph), optically centered above the usage bar.
// Same proportions as the 16pt glyph: each bar 3 wide, 12 tall, leaning 3.5, spaced 5 apart.
let unit: CGFloat = 26
let glyphWidth = (2 * 5 + 6.5) * unit
let glyphHeight = 12 * unit
let glyphOrigin = CGPoint(x: (canvas - glyphWidth) / 2, y: canvas / 2 - glyphHeight / 2 + 70)
let bars = CGMutablePath()
for index in 0..<3 {
    let x = glyphOrigin.x + CGFloat(index) * 5 * unit
    bars.move(to: CGPoint(x: x, y: glyphOrigin.y))
    bars.addLine(to: CGPoint(x: x + 3 * unit, y: glyphOrigin.y))
    bars.addLine(to: CGPoint(x: x + 6.5 * unit, y: glyphOrigin.y + glyphHeight))
    bars.addLine(to: CGPoint(x: x + 3.5 * unit, y: glyphOrigin.y + glyphHeight))
    bars.closeSubpath()
}
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(bars)
ctx.setFillColor(CGColor(gray: 1, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Usage bar beneath the glyph: translucent track, pink fill
let barWidth: CGFloat = 430
let barHeight: CGFloat = 54
let barRect = CGRect(x: (canvas - barWidth) / 2, y: glyphOrigin.y - 110, width: barWidth, height: barHeight)
ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil))
ctx.setFillColor(CGColor(gray: 1, alpha: 0.16))
ctx.fillPath()
let fillRect = CGRect(x: barRect.minX, y: barRect.minY, width: barWidth * 0.42, height: barHeight)
ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil))
ctx.setFillColor(CGColor(red: 1.0, green: 0.36, blue: 0.67, alpha: 1))
ctx.fillPath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
