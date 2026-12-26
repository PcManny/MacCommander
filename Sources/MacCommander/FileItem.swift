import AppKit
import UniformTypeIdentifiers

struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let isSymlink: Bool
    let isParent: Bool
    let size: Int64
    let modified: Date
    let kind: String
    /// Farbe des Finder-Tags (0 = keine) und Zeitpunkt der letzten Änderung an Tag/Symbol
    var label = 0
    var stamp = Date.distantPast

    var id: URL { url }

    var isRemote: Bool { !url.isFileURL }

    /// Ordner (keine Pakete wie .app) – werden beim Öffnen betreten.
    var isFolderLike: Bool { isDirectory && !isPackage }

    var sortSize: Int64 { isFolderLike ? -1 : size }

    var displayName: String { isParent ? ".." : name }

    var sizeText: String {
        if isParent { return "" }
        if isFolderLike { return "<DIR>" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var dateText: String {
        if isParent { return "" }
        return FileItem.dateFormatter.string(from: modified)
    }

    nonisolated(unsafe) static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
        .fileSizeKey, .totalFileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey, .nameKey,
        .labelNumberKey, .attributeModificationDateKey
    ]

    static func parent(of url: URL) -> FileItem {
        FileItem(url: url.deletingLastPathComponent(), name: "..", isDirectory: true, isPackage: false,
                 isHidden: false, isSymlink: false, isParent: true, size: 0,
                 modified: .distantPast, kind: "")
    }

    init(url: URL, name: String, isDirectory: Bool, isPackage: Bool, isHidden: Bool, isSymlink: Bool,
         isParent: Bool, size: Int64, modified: Date, kind: String) {
        self.url = url; self.name = name; self.isDirectory = isDirectory; self.isPackage = isPackage
        self.isHidden = isHidden; self.isSymlink = isSymlink; self.isParent = isParent
        self.size = size; self.modified = modified; self.kind = kind
    }

    /// Eintrag auf einem FTP/SFTP-Server
    init(remote e: RemoteEntry, in dir: URL) {
        let path = RemotePath.join(RemotePath.path(of: dir), e.name)
        self.url = RemotePath.url(dir, path: path)
        self.name = e.name
        self.isDirectory = e.isDir
        self.isPackage = false
        self.isHidden = e.name.hasPrefix(".")
        self.isSymlink = e.isLink
        self.isParent = false
        self.size = e.size
        self.modified = e.modified
        if e.isDir {
            self.kind = "Ordner"
        } else {
            let ext = (e.name as NSString).pathExtension
            self.kind = UTType(filenameExtension: ext)?.localizedDescription ?? "Dokument"
        }
    }

    init(url: URL) {
        let v = try? url.resourceValues(forKeys: Set(FileItem.resourceKeys))
        var dir = v?.isDirectory ?? false
        let link = v?.isSymbolicLink ?? false
        if link {
            let resolved = url.resolvingSymlinksInPath()
            dir = (try? resolved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        }
        self.url = url
        self.name = v?.name ?? url.lastPathComponent
        self.isDirectory = dir
        self.isPackage = v?.isPackage ?? false
        self.isHidden = v?.isHidden ?? url.lastPathComponent.hasPrefix(".")
        self.isSymlink = link
        self.isParent = false
        self.size = Int64(v?.totalFileSize ?? v?.fileSize ?? 0)
        self.modified = v?.contentModificationDate ?? .distantPast
        self.kind = v?.localizedTypeDescription ?? ""
        self.label = v?.labelNumber ?? 0
        self.stamp = v?.attributeModificationDate ?? .distantPast
    }
}

@MainActor
enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for item: FileItem) -> NSImage {
        if item.isParent {
            return NSImage(systemSymbolName: "arrow.turn.left.up", accessibilityDescription: nil) ?? NSImage()
        }
        let ext = item.url.pathExtension.lowercased()
        if item.isRemote {
            let k = item.isDirectory ? "remote:dir" : "remote:" + ext
            if let img = cache.object(forKey: k as NSString) { return img }
            let type: UTType = item.isDirectory ? .folder : (UTType(filenameExtension: ext) ?? .data)
            let img = NSWorkspace.shared.icon(for: type)
            img.size = NSSize(width: 32, height: 32)
            cache.setObject(img, forKey: k as NSString)
            return img
        }
        let key: String = (item.isDirectory || ext.isEmpty || ext == "app") ? "\(item.url.path)|\(item.label)|\(item.stamp.timeIntervalSince1970)" : "ext:" + ext
        if let img = cache.object(forKey: key as NSString) { return img }
        var img = NSWorkspace.shared.icon(forFile: item.url.path)
        if item.isFolderLike, let tag = TagColor(rawValue: item.label), !TagColor.hasCustomIcon(item.url) {
            img = tag.tint(img)
        }
        img.size = NSSize(width: 32, height: 32)
        cache.setObject(img, forKey: key as NSString)
        return img
    }
}
