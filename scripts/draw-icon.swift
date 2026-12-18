// Draws the NativeLichess app icon (an original design) as a 1024×1024 PNG.
// Usage: swift scripts/draw-icon.swift out.png
import AppKit

let size = 1024.0
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
// Work in top-left coordinates like a design tool.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)
let space = CGColorSpaceCreateDeviceRGB()

// macOS icon grid: an 824-pt rounded square centred in the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

// Drop shadow under the whole tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(bodyPath)
ctx.setFillColor(rgb(0x14241F))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()

// Background: deep green, lighter at the top.
let bg = CGGradient(colorsSpace: space, colors: [rgb(0x2F5A4B), rgb(0x10241D)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 700), options: [])

// A board floor in perspective, vanishing above the centre.
let vx = 512.0, vy = 300.0, h = 700.0
let zs: [Double] = stride(from: 1.0, through: 3.2, by: 0.3).map { $0 }.reversed()
let light = rgb(0xEAD5AF), dark = rgb(0xAB7D52)
for (ri, zFar) in zs.enumerated() {
    let zNear = zFar - 0.3
    guard zNear > 0.55 else { continue }
    let yFar = vy + h / zFar, yNear = vy + h / zNear
    for i in -8..<8 {
        let x0 = Double(i) * 200, x1 = x0 + 200
        let p = CGMutablePath()
        p.move(to: CGPoint(x: vx + x0 / zFar, y: yFar))
        p.addLine(to: CGPoint(x: vx + x1 / zFar, y: yFar))
        p.addLine(to: CGPoint(x: vx + x1 / zNear, y: yNear))
        p.addLine(to: CGPoint(x: vx + x0 / zNear, y: yNear))
        p.closeSubpath()
        ctx.addPath(p)
        ctx.setFillColor((i + ri) % 2 == 0 ? light : dark)
        ctx.fillPath()
    }
}
// Fade the far edge of the board into the background.
let horizon = vy + h / zs[0]
let fog = CGGradient(colorsSpace: space, colors: [rgb(0x1E3A31, 1), rgb(0x1E3A31, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fog, start: CGPoint(x: 512, y: horizon - 2), end: CGPoint(x: 512, y: horizon + 150), options: [.drawsBeforeStartLocation])
// Gentle darkening toward the bottom edge for depth.
let shade = CGGradient(colorsSpace: space, colors: [rgb(0x000000, 0), rgb(0x000000, 0.28)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(shade, start: CGPoint(x: 512, y: 700), end: CGPoint(x: 512, y: 924), options: [])

// The king's shadow on the board.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 30, color: rgb(0x000000, 0.55))
ctx.addEllipse(in: CGRect(x: 512 - 215, y: 778, width: 430, height: 52))
ctx.setFillColor(rgb(0x000000, 0.35))
ctx.fillPath()
ctx.restoreGState()

// A soft light behind the piece.
let glow = CGGradient(colorsSpace: space, colors: [rgb(0x6FB89A, 0.38), rgb(0x6FB89A, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 430), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 430), endRadius: 400, options: [])

// The king, drawn part by part from back to front. Each part gets a dark outline and then
// its fill, so parts in front draw their outline over the ones behind (like a printed piece).
func rr(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ r: Double) -> CGPath {
    CGPath(roundedRect: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), cornerWidth: r, cornerHeight: r, transform: nil)
}
let bell = CGMutablePath()
bell.move(to: CGPoint(x: 376, y: 700))
bell.addQuadCurve(to: CGPoint(x: 446, y: 476), control: CGPoint(x: 452, y: 620))
bell.addLine(to: CGPoint(x: 578, y: 476))
bell.addQuadCurve(to: CGPoint(x: 648, y: 700), control: CGPoint(x: 572, y: 620))
bell.closeSubpath()
// Each part is one or more shapes outlined and filled together (the cross is two bars).
let parts: [[CGPath]] = [
    [rr(458, 266, 566, 302, 10), rr(494, 230, 530, 366, 10)],          // cross
    [CGPath(ellipseIn: CGRect(x: 512 - 76, y: 352, width: 152, height: 116), transform: nil)], // head
    [bell],                                                            // body
    [rr(410, 444, 614, 486, 18)],                                      // upper collar
    [rr(352, 688, 672, 738, 20)],                                      // lower collar
    [rr(316, 728, 708, 802, 28)],                                      // base
]
let union = CGMutablePath()
for part in parts { for p in part { union.addPath(p) } }

// One shadow for the whole piece.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 26, color: rgb(0x000000, 0.5))
ctx.addPath(union)
ctx.setLineWidth(28)
ctx.setLineJoin(.round)
ctx.setStrokeColor(rgb(0x231A12))
ctx.replacePathWithStrokedPath()
ctx.addPath(union)
ctx.fillPath()
ctx.restoreGState()

let ivory = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF), rgb(0xF4EFE7), rgb(0xD6CDBF)] as CFArray, locations: [0, 0.5, 1])!
let side = CGGradient(colorsSpace: space, colors: [rgb(0x000000, 0), rgb(0x000000, 0.12)] as CFArray, locations: [0, 1])!
let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
for part in parts {
    for p in part { ctx.addPath(p) }
    ctx.setLineWidth(28)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(rgb(0x231A12))
    ctx.strokePath()
    ctx.saveGState()
    for p in part { ctx.addPath(p) }
    ctx.clip(using: .winding)
    ctx.drawLinearGradient(ivory, start: CGPoint(x: 420, y: 230), end: CGPoint(x: 620, y: 800), options: extend)
    ctx.drawLinearGradient(side, start: CGPoint(x: 480, y: 0), end: CGPoint(x: 700, y: 0), options: extend)
    ctx.restoreGState()
}

ctx.restoreGState() // end tile clip

// A faint light edge around the tile.
ctx.addPath(bodyPath)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.10))
ctx.setLineWidth(3)
ctx.strokePath()

let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
