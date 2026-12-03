import AppKit
import SwiftUI

/// Informationen zu einer Datei oder einem Ordner (⌘I)
struct InfoView: View {
    @EnvironmentObject var state: AppState
    let item: FileItem

    @State private var folderSize: Int64?
    @State private var folderCount = 0
    @State private var created: Date?
    @State private var permissions = ""
    @State private var owner = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: bigIcon)
                    .resizable().interpolation(.high)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.title3.bold()).lineLimit(2).textSelection(.enabled)
                    Text(item.kind).foregroundStyle(.secondary)
                }
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                row("Größe", sizeText)
                row("Ort", location)
                if let created { row("Erstellt", Self.fmt.string(from: created)) }
                row("Geändert", item.modified == .distantPast ? "–" : Self.fmt.string(from: item.modified))
                if !permissions.isEmpty { row("Rechte", permissions) }
                if !owner.isEmpty { row("Eigentümer", owner) }
                if item.isSymlink, item.url.isFileURL {
                    row("Verweist auf", item.url.resolvingSymlinksInPath().path)
                }
            }
            HStack {
                if item.url.isFileURL {
                    Button("Im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                }
                Spacer()
                Button("OK") { state.sheet = nil }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 460)
        .task { await load() }
    }

    private var bigIcon: NSImage {
        if item.url.isFileURL {
            let img = NSWorkspace.shared.icon(forFile: item.url.path)
            img.size = NSSize(width: 128, height: 128)
            return img
        }
        return IconCache.icon(for: item)
    }

    private var location: String {
        let dir = item.url.deletingLastPathComponent()
        return dir.isFileURL ? dir.path : (dir.absoluteString.removingPercentEncoding ?? dir.absoluteString)
    }

    private var sizeText: String {
        let fmt = { (b: Int64) in ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
        if item.isFolderLike {
            if !item.url.isFileURL { return "Ordner auf dem Server" }
            guard let s = folderSize else { return "wird berechnet …" }
            return "\(fmt(s)) · \(folderCount) Objekte"
        }
        return "\(fmt(item.size)) (\(item.size.formatted()) Byte)"
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled).lineLimit(3).truncationMode(.middle)
        }
    }

    private func load() async {
        guard item.url.isFileURL else { return }
        let url = item.url
        if let a = try? FileManager.default.attributesOfItem(atPath: url.path) {
            created = a[.creationDate] as? Date
            if let p = a[.posixPermissions] as? Int { permissions = Self.permString(p) }
            let o = a[.ownerAccountName] as? String ?? ""
            let g = a[.groupOwnerAccountName] as? String ?? ""
            owner = g.isEmpty ? o : "\(o) / \(g)"
        }
        if item.isFolderLike {
            let (size, count) = await Task.detached(priority: .utility) { Self.measure(url) }.value
            folderSize = size
            folderCount = count
        }
    }

    nonisolated static func measure(_ url: URL) -> (Int64, Int) {
        var total: Int64 = 0, count = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return (0, 0) }
        for case let f as URL in e {
            count += 1
            if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
            }
        }
        return (total, count)
    }

    static func permString(_ p: Int) -> String {
        let chars = ["r", "w", "x"]
        var s = ""
        for i in (0..<9).reversed() { s += (p & (1 << i)) != 0 ? chars[(8 - i) % 3] : "-" }
        return "\(s)  (\(String(p, radix: 8)))"
    }

    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        return f
    }()
}
