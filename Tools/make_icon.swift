// Erzeugt das bunte App-Symbol (AppIcon.icns) für MacCommander.
// Aufruf: swift Tools/make_icon.swift <Ausgabeordner>
import AppKit
import CoreGraphics

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)

    // --- Hintergrund-Squircle mit Schatten
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = roundedRect(body, 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
    ctx.addPath(bodyPath); ctx.setFillColor(rgb(0.4, 0.2, 0.9)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [
        rgb(0.20, 0.35, 1.00), rgb(0.55, 0.22, 0.95), rgb(1.00, 0.27, 0.55), rgb(1.00, 0.62, 0.10)
    ] as CFArray, locations: [0, 0.35, 0.7, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
    // Glanz oben
    let gloss = CGGradient(colorsSpace: cs, colors: [rgb(1, 1, 1, 0.28), rgb(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
    ctx.restoreGState()

    // --- Zwei Dateifenster
    func panel(x: CGFloat, header: CGColor, rows: [CGColor]) {
        let r = CGRect(x: x, y: 215, width: 318, height: 560)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: rgb(0, 0, 0, 0.30))
        ctx.addPath(roundedRect(r, 44)); ctx.setFillColor(rgb(1, 1, 1, 0.96)); ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(roundedRect(r, 44)); ctx.clip()
        ctx.setFillColor(header)
        ctx.fill(CGRect(x: x, y: 775 - 92, width: 318, height: 92))
        // Fensterpunkte
        for (i, c) in [rgb(1, 0.37, 0.35), rgb(1, 0.78, 0.2), rgb(0.2, 0.8, 0.35)].enumerated() {
            ctx.setFillColor(rgb(1, 1, 1, 0.9))
            ctx.fillEllipse(in: CGRect(x: x + 30 + CGFloat(i) * 40, y: 712, width: 28, height: 28))
            ctx.setFillColor(c)
            ctx.fillEllipse(in: CGRect(x: x + 34 + CGFloat(i) * 40, y: 716, width: 20, height: 20))
        }
        ctx.restoreGState()

        // Zeilen
        for (i, c) in rows.enumerated() {
            let y = 610 - CGFloat(i) * 70
            ctx.setFillColor(c)
            ctx.addPath(roundedRect(CGRect(x: x + 28, y: y, width: 46, height: 40), 10)); ctx.fillPath()
            let w: CGFloat = [210, 160, 190, 140, 180, 120][i % 6]
            ctx.setFillColor(rgb(0.80, 0.82, 0.88))
            ctx.addPath(roundedRect(CGRect(x: x + 90, y: y + 10, width: w, height: 20), 10)); ctx.fillPath()
        }
    }

    panel(x: 152, header: rgb(0.16, 0.47, 0.98),
          rows: [rgb(1, 0.78, 0.15), rgb(0.2, 0.75, 0.95), rgb(0.35, 0.85, 0.35), rgb(1, 0.45, 0.25), rgb(0.7, 0.4, 1), rgb(1, 0.3, 0.55)])
    panel(x: 554, header: rgb(1.0, 0.45, 0.10),
          rows: [rgb(0.35, 0.85, 0.35), rgb(1, 0.3, 0.55), rgb(1, 0.78, 0.15), rgb(0.2, 0.75, 0.95), rgb(1, 0.45, 0.25), rgb(0.7, 0.4, 1)])

    // --- Austausch-Knopf in der Mitte
    let c = CGPoint(x: 512, y: 470)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 16, color: rgb(0, 0, 0, 0.4))
    ctx.setFillColor(rgb(1, 1, 1))
    ctx.fillEllipse(in: CGRect(x: c.x - 105, y: c.y - 105, width: 210, height: 210))
    ctx.restoreGState()
    let ring = CGGradient(colorsSpace: cs, colors: [rgb(0.2, 0.85, 0.45), rgb(0.1, 0.65, 0.95)] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - 88, y: c.y - 88, width: 176, height: 176)); ctx.clip()
    ctx.drawLinearGradient(ring, start: CGPoint(x: c.x, y: c.y + 88), end: CGPoint(x: c.x, y: c.y - 88), options: [])
    ctx.restoreGState()

    func arrow(y: CGFloat, right: Bool) {
        let dir: CGFloat = right ? 1 : -1
        let p = CGMutablePath()
        let shaftStart = c.x - 52 * dir, tipX = c.x + 58 * dir, headBase = c.x + 14 * dir
        p.move(to: CGPoint(x: shaftStart, y: y + 11))
        p.addLine(to: CGPoint(x: headBase, y: y + 11))
        p.addLine(to: CGPoint(x: headBase, y: y + 32))
        p.addLine(to: CGPoint(x: tipX, y: y))
        p.addLine(to: CGPoint(x: headBase, y: y - 32))
        p.addLine(to: CGPoint(x: headBase, y: y - 11))
        p.addLine(to: CGPoint(x: shaftStart, y: y - 11))
        p.closeSubpath()
        ctx.addPath(p); ctx.setFillColor(rgb(1, 1, 1)); ctx.fillPath()
    }
    arrow(y: c.y + 34, right: true)
    arrow(y: c.y - 34, right: false)

    return ctx.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = out.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(cgImage: drawIcon(size: px))
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
let preview = NSBitmapImageRep(cgImage: drawIcon(size: 1024))
try preview.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("AppIcon.png"))
print("ok")
