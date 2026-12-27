// Draws the app icon's layers:  swiftc Tools/icon/draw.swift -o build/draw-icon && build/draw-icon
// (Apps/MacNeo/Resources/AppIcon.icon/icon.json puts them together.)
import AppKit

let out = URL(fileURLWithPath: "Apps/MacNeo/Resources/AppIcon.icon/Assets")
let size = 1024.0
func layer(_ name: String, _ draw: (CGContext) -> Void) {
    let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c)
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func circle(_ c: CGContext, _ p: CGPoint, _ r: Double) { c.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
func shade(_ c: CGContext, _ a: CGColor, _ b: CGColor, from: CGPoint, to: CGPoint) {
    c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [a, b] as CFArray, locations: [0, 1])!, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
let gold = (light: colour(1, 0.90, 0.60), middle: colour(0.93, 0.69, 0.22), dark: colour(0.50, 0.28, 0.07))

// Bulbs all round the edge, as on an arcade's sign: every other one's lit.
layer("bulbs") { c in
    let edge = CGRect(x: 118, y: 118, width: size - 236, height: size - 236), corner = 150.0, count = 32
    // (Even steps along a rounded square.)
    let side = edge.width - corner * 2, bend = Double.pi / 2 * corner, all = (side + bend) * 4
    for i in 0..<count {
        var at = all * Double(i) / Double(count) + side / 2, p = CGPoint.zero
        for turn in 0..<5 {
            // One side, and then the corner after it; the whole of it turned for the next.
            let a = Double(turn) * -Double.pi / 2, half = edge.width / 2
            var q: CGPoint?
            if at < side { q = CGPoint(x: -side / 2 + at, y: half) } else if at < side + bend { let b = (at - side) / corner; q = CGPoint(x: side / 2 + sin(b) * corner, y: half - corner + cos(b) * corner) }
            if let q { p = CGPoint(x: 512 + q.x * cos(a) - q.y * sin(a), y: 512 + q.x * sin(a) + q.y * cos(a)); break }
            at -= side + bend
        }
        let lit = i % 2 == 0, r = 19.0
        if lit {
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [colour(1, 0.72, 0.2, 0.6), colour(1, 0.6, 0.1, 0)] as CFArray, locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: 52, options: [])
        }
        c.saveGState()
        circle(c, p, r); c.clip()
        shade(c, lit ? gold.light : colour(0.42, 0.27, 0.12), lit ? gold.middle : colour(0.20, 0.12, 0.05), from: CGPoint(x: p.x, y: p.y + r), to: CGPoint(x: p.x, y: p.y - r))
        c.restoreGState()
    }
}

// The stick, leaning a little, with a ball on top.
layer("stick") { c in
    c.translateBy(x: 512, y: 372); c.rotate(by: -0.16)
    // What it comes out of.
    c.saveGState()
    c.rotate(by: 0.16)
    c.addEllipse(in: CGRect(x: -178, y: -62, width: 356, height: 124)); c.clip()
    shade(c, colour(0.30, 0.28, 0.26), colour(0.05, 0.045, 0.04), from: CGPoint(x: 0, y: 62), to: CGPoint(x: 0, y: -62))
    c.restoreGState()
    c.saveGState()
    c.addPath(CGPath(roundedRect: CGRect(x: -29, y: -12, width: 58, height: 330), cornerWidth: 26, cornerHeight: 26, transform: nil)); c.clip()
    shade(c, colour(0.95, 0.93, 0.90), colour(0.36, 0.33, 0.30), from: CGPoint(x: -20, y: 0), to: CGPoint(x: 29, y: 0))
    c.restoreGState()
    let ball = CGPoint(x: 0, y: 352), r = 136.0
    c.saveGState()
    circle(c, ball, r); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [gold.light, gold.middle, gold.dark] as CFArray, locations: [0, 0.45, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: ball.x - 42, y: ball.y + 52), startRadius: 0, endCenter: CGPoint(x: ball.x - 12, y: ball.y + 14), endRadius: r * 1.16, options: .drawsAfterEndLocation)
    c.restoreGState()
}

// Four buttons in the curve that fingers make, across the front.
layer("buttons") { c in
    for i in 0..<4 {
        let p = CGPoint(x: 512 + (Double(i) - 1.5) * 164, y: 266 + [-22.0, 12, 16, -8][i]), r = 71.0
        c.saveGState()
        circle(c, p, r); c.clip()
        shade(c, gold.light, gold.dark, from: CGPoint(x: p.x, y: p.y + r), to: CGPoint(x: p.x, y: p.y - r))
        c.restoreGState()
        c.saveGState()
        circle(c, p, r - 13); c.clip()
        shade(c, colour(0.02, 0.015, 0.01), colour(0.30, 0.26, 0.22), from: CGPoint(x: p.x - 20, y: p.y + r), to: CGPoint(x: p.x + 20, y: p.y - r))
        c.restoreGState()
        c.saveGState()
        circle(c, p, r - 24); c.clip()
        shade(c, colour(0.27, 0.24, 0.21), colour(0.05, 0.04, 0.03), from: CGPoint(x: p.x - 20, y: p.y + r), to: CGPoint(x: p.x + 20, y: p.y - r))
        c.restoreGState()
    }
}
