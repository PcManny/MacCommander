import AppKit
import QuickLook
import SwiftUI

/// Vorschau (Leertaste). Eigenes Objekt statt AppState, damit beim Durchblättern nicht das ganze Fenster neu zeichnet.
@MainActor
final class PreviewModel: ObservableObject {
    @Published var url: URL? {
        didSet { if url == nil { download?.cancel(); download = nil } }
    }
    private var download: Task<Void, Never>?

    var isOpen: Bool { url != nil }

    /// `delay`: beim Durchblättern auf einem Server erst laden, wenn man auf einer Datei stehen bleibt
    func show(_ item: FileItem, in pane: PaneModel, delay: Duration = .zero) {
        download?.cancel()
        download = nil
        guard item.isRemote else {
            if url != item.url { url = item.url }
            return
        }
        guard !item.isFolderLike else { return }
        download = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let local = await pane.downloadTemp(item), !Task.isCancelled else { return }
            self?.url = local
        }
    }
}

struct PreviewHost: ViewModifier {
    @ObservedObject var model: PreviewModel
    func body(content: Content) -> some View { content.quickLookPreview($model.url) }
}

/// Teilen-Menü von macOS (AirDrop, Nachrichten, Mail …)
@MainActor
enum Sharing {
    private static var picker: NSSharingServicePicker?

    static func show(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        // Erst das Rechtsklick-Menü schließen lassen
        DispatchQueue.main.async {
            guard let window = NSApp.mainWindow ?? NSApp.keyWindow, let view = window.contentView else { return }
            let p = view.convert(MouseDownDetector.lastRightClick ?? window.mouseLocationOutsideOfEventStream, from: nil)
            let new = NSSharingServicePicker(items: files)
            picker = new
            new.show(relativeTo: NSRect(x: p.x, y: p.y, width: 1, height: 1), of: view, preferredEdge: .maxX)
        }
    }
}
