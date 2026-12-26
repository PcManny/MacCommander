import AppKit
import SwiftUI

/// Farben der Finder-Tags. Der Finder färbt Ordner mit Tag ein, NSWorkspace liefert das farbige Bild aber nur,
/// wenn der Ordner zusätzlich ein eigenes Symbol hat. Darum färbt MacCommander selbst.
enum TagColor: Int, CaseIterable, Identifiable {
    // Nummern wie im Finder (labelNumber), Reihenfolge wie im Finder-Menü
    case red = 6, orange = 7, yellow = 5, green = 2, blue = 4, purple = 3, gray = 1

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .red: "Rot"; case .orange: "Orange"; case .yellow: "Gelb"; case .green: "Grün"
        case .blue: "Blau"; case .purple: "Lila"; case .gray: "Grau"
        }
    }

    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .red: (0.93, 0.28, 0.27); case .orange: (0.97, 0.57, 0.18); case .yellow: (0.96, 0.79, 0.22)
        case .green: (0.38, 0.76, 0.34); case .blue: (0.22, 0.52, 0.95); case .purple: (0.67, 0.41, 0.87)
        case .gray: (0.58, 0.58, 0.60)
        }
    }

    var nsColor: NSColor { NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }

    /// Farbiger Punkt fürs Menü
    var dot: NSImage {
        let color = nsColor
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            color.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true
        }
    }

    /// Setzt die Farbe (nil = keine). Andere, eigene Tags bleiben erhalten.
    static func set(_ color: TagColor?, on url: URL) throws {
        let u = url as NSURL
        u.removeAllCachedResourceValues()
        var value: AnyObject?
        try u.getResourceValue(&value, forKey: .tagNamesKey)
        let system = Set(NSWorkspace.shared.fileLabels)
        let own = (value as? [String] ?? []).filter { n in !allCases.contains { $0.name == n } && !system.contains(n) }
        try u.setResourceValue(own + (color.map { [$0.name] } ?? []), forKey: .tagNamesKey)
        u.removeAllCachedResourceValues()
        // Mac in anderer Sprache kennt „Rot“ nicht als Farbe: dann den Namen des Systems nehmen
        guard let color else { return }
        var number: AnyObject?
        try u.getResourceValue(&number, forKey: .labelNumberKey)
        let labels = NSWorkspace.shared.fileLabels
        if number as? Int != color.rawValue, labels.indices.contains(color.rawValue) {
            try u.setResourceValue(own + [labels[color.rawValue]], forKey: .tagNamesKey)
            u.removeAllCachedResourceValues()
        }
    }

    /// Hat der Ordner ein eigenes Bild/Symbol? Dann hat macOS ihn schon richtig gezeichnet.
    static func hasCustomIcon(_ url: URL) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        return getxattr(url.path, "com.apple.FinderInfo", &info, 32, 0, 0) >= 9 && info[8] & 0x04 != 0
    }

    /// Färbt das blaue Ordnerbild um; Licht und Schatten bleiben erhalten.
    func tint(_ icon: NSImage) -> NSImage {
        let n = 256
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return icon }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        icon.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        let p = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        let base = 0.66   // Helligkeit der blauen Ordnerfläche
        let c = [rgb.r, rgb.g, rgb.b]
        for i in stride(from: 0, to: n * n * 4, by: 4) where p[i + 3] > 0 {
            let a = Double(p[i + 3])
            let light = min((0.2126 * Double(p[i]) + 0.7152 * Double(p[i + 1]) + 0.0722 * Double(p[i + 2])) / a, 1)
            for k in 0..<3 {
                let v = light <= base ? c[k] * light / base : c[k] + (1 - c[k]) * (light - base) / (1 - base)
                p[i + k] = UInt8(min(max(v * a, 0), a))
            }
        }
        guard let cg = ctx.makeImage() else { return icon }
        return NSImage(cgImage: cg, size: NSSize(width: 32, height: 32))
    }
}

/// Farbpunkt hinter dem Namen einer Datei mit Tag (Ordner sind selbst farbig)
struct TagDot: View {
    let item: FileItem
    var body: some View {
        if !item.isFolderLike, let tag = TagColor(rawValue: item.label) {
            Circle().fill(Color(nsColor: tag.nsColor)).frame(width: 8, height: 8)
        }
    }
}
