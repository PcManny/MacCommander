import QuickLookThumbnailing
import SwiftUI

struct PaneView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var pane: PaneModel
    let side: Side
    var focus: FocusState<Side?>.Binding

    private var isActive: Bool { state.active == side }
    @State private var anchor: URL?

    var body: some View {
        VStack(spacing: 0) {
            QuickAccessBar(pane: pane, side: side)
            Divider()
            TabStrip(pane: pane, side: side, isActive: isActive)
            PathHeader(pane: pane, side: side, isActive: isActive)
            fileArea
            StatusLine(pane: pane, side: side, isActive: isActive)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isActive ? side.accent : Color.gray.opacity(0.3), lineWidth: isActive ? 2 : 1)
        )
        .padding(2)
        // Klick irgendwo in die Seite macht sie aktiv – ohne Gesten, damit Ziehen (Drag & Drop) funktioniert
        .background(MouseDownDetector(onMouseDown: { state.active = side }, dragURLs: { row in
            guard pane.viewMode == .details, row < pane.items.count else { return [] }
            let item = pane.items[row]
            guard !item.isParent, !item.isRemote else { return [] }
            // gezogene Zeile ist markiert → alle markierten mitnehmen
            if pane.selection.contains(item.id) {
                return pane.selectedItems.filter { !$0.isRemote }.map(\.url)
            }
            return [item.url]
        }))
    }

    private var fileTable: some View {
        Table(of: FileItem.self, selection: $pane.selection, sortOrder: $pane.sortOrder) {
            TableColumn("Name", value: \FileItem.name, comparator: .localizedStandard) { item in
                HStack(spacing: 6) {
                    if item.isParent {
                        Image(systemName: "arrow.turn.left.up")
                            .foregroundStyle(side.accent)
                            .frame(width: 18, height: 18)
                    } else {
                        Image(nsImage: IconCache.icon(for: item))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 18, height: 18)
                    }
                    Text(item.displayName)
                        .fontWeight(item.isFolderLike ? .semibold : .regular)
                        .foregroundStyle(item.isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isSymlink {
                        Image(systemName: "arrowshape.turn.up.right.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.teal)
                    }
                }
            }
            .width(min: 180, ideal: 320)

            TableColumn("Größe", value: \FileItem.sortSize) { item in
                Text(item.sizeText)
                    .monospacedDigit()
                    .foregroundStyle(item.isFolderLike ? AnyShapeStyle(side.accent) : AnyShapeStyle(.secondary))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 85)

            TableColumn("Geändert", value: \FileItem.modified) { item in
                Text(item.dateText).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 130)

            TableColumn("Art", value: \FileItem.kind, comparator: .localizedStandard) { item in
                Text(item.kind).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 60, ideal: 110)
        } rows: {
            ForEach(pane.items) { item in
                if item.isParent {
                    TableRow(item)
                } else {
                    TableRow(item).itemProvider { item.isRemote ? nil : NSItemProvider(object: item.url as NSURL) }
                }
            }
        }
        .focused(focus, equals: side)
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: URL.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            state.active = side
            if let id = ids.first, let item = pane.items.first(where: { $0.id == id }) { pane.open(item) }
        }
    }

    @ViewBuilder
    private var fileArea: some View {
        Group {
            switch pane.viewMode {
            case .details: fileTable
            case .brief, .icons: fileGrid
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let move = NSEvent.modifierFlags.contains(.command)
            let sources = urls.filter { $0.deletingLastPathComponent().standardizedFileURL != pane.currentURL }
            guard !sources.isEmpty else { return false }
            state.transfer(sources, to: pane.currentURL, move: move)
            return true
        }
        .onChange(of: pane.selection) { _, _ in
            if pane.userChangedSelection {
                pane.userChangedSelection = false
                if !isActive { state.active = side }
            }
        }
        .overlay {
            if pane.isLoading && pane.items.count <= 1 {
                ProgressView("Lade …").controlSize(.small)
            } else if let err = pane.loadError {
                VStack(spacing: 8) {
                    Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                        .font(.largeTitle).foregroundStyle(.orange)
                    Text(err).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    if pane.isRemote {
                        Button("Verbindungen öffnen…") { state.showConnections = true }
                    } else if NetworkLogin.isNetworkVolume(pane.currentURL) {
                        Button("Mit Benutzername und Passwort anmelden…") {
                            state.active = side
                            state.networkLogin(for: pane.currentURL)
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Hier bist du nur Gast. Mit Name und Passwort eines Benutzers auf dem anderen Mac siehst du dessen ganzen Benutzerordner.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    } else if AdminAccess.canOffer(for: pane.currentURL) {
                        Button("Zugriff erlauben (Administrator-Passwort)…") {
                            state.allowAdminAccess(for: pane.currentURL)
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Der Ordner gehört einem anderen Benutzer. Nach Eingabe eines Administrator-Passworts darfst du dessen Dateien lesen und kopieren.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Festplattenvollzugriff…") { FullDiskAccess.shared.ask() }
                            .controlSize(.small)
                    } else {
                        Button("Zugriff erlauben…") {
                            FullDiskAccess.shared.ask()
                        }
                        Text("Dort beim Eintrag MacCommander den Regler einschalten, dann die App neu starten.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
        }
    }

    // MARK: - Kurze Liste und Symbole

    private var fileGrid: some View {
        let icons = pane.viewMode == .icons
        let columns = icons
            ? [GridItem(.adaptive(minimum: 100, maximum: 130), spacing: 6)]
            : [GridItem(.adaptive(minimum: 210), spacing: 4)]
        return ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: icons ? 8 : 1) {
                ForEach(pane.items) { item in
                    gridItem(item, icons: icons)
                }
            }
            .padding(6)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture { state.active = side }
    }

    @ViewBuilder
    private func gridItem(_ item: FileItem, icons: Bool) -> some View {
        let cell = gridCell(item, icons: icons)
            .contentShape(Rectangle())
            .onTapGesture { click(item) }
            .contextMenu { contextMenu(for: pane.selection.contains(item.id) ? pane.selection : [item.id]) }
        if item.isParent || item.isRemote { cell } else {
            cell.onDrag { NSItemProvider(object: item.url as NSURL) }
        }
    }

    @ViewBuilder
    private func gridCell(_ item: FileItem, icons: Bool) -> some View {
        let selected = pane.selection.contains(item.id)
        if icons {
            VStack(spacing: 4) {
                Thumb(item: item, size: 56, tint: side.accent)
                Text(item.displayName)
                    .font(.system(size: 11, weight: item.isFolderLike ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .foregroundStyle(selected ? .white : (item.isHidden ? .secondary : .primary))
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(selected ? side.accent : .clear))
            }
            .frame(width: 104, height: 96, alignment: .top)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? side.accent.opacity(0.15) : .clear))
        } else {
            HStack(spacing: 5) {
                Thumb(item: item, size: 16, tint: side.accent)
                Text(item.displayName)
                    .font(.system(size: 12, weight: item.isFolderLike ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? AnyShapeStyle(.white) : (item.isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(selected ? side.accent : .clear))
        }
    }

    /// Klick: auswählen (⌘ = dazu, ⇧ = Bereich), Doppelklick: öffnen
    private func click(_ item: FileItem) {
        state.active = side
        let ev = NSApp.currentEvent
        if ev?.clickCount ?? 1 >= 2 {
            pane.open(item); return
        }
        let flags = ev?.modifierFlags ?? []
        if flags.contains(.command) {
            if pane.selection.contains(item.id) { pane.selection.remove(item.id) } else { pane.selection.insert(item.id) }
        } else if flags.contains(.shift), let a = anchor,
                  let i = pane.items.firstIndex(where: { $0.id == a }),
                  let j = pane.items.firstIndex(where: { $0.id == item.id }) {
            pane.selection = Set(pane.items[min(i, j)...max(i, j)].map(\.id))
            return
        } else {
            pane.selection = [item.id]
        }
        anchor = item.id
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<URL>) -> some View {
        let items = pane.items.filter { ids.contains($0.id) && !$0.isParent }
        if !items.isEmpty {
            Button("Öffnen") {
                items.forEach { pane.open($0) }
            }
            Button("Ansehen") { state.active = side; state.view() }
            Button("Informationen") { state.active = side; state.showInfo() }
            Divider()
            Button("Kopieren nach gegenüber") { state.active = side; state.askTransfer(move: false) }
            Button("Verschieben nach gegenüber") { state.active = side; state.askTransfer(move: true) }
            Button("Umbenennen") { state.active = side; state.askRename() }
            Button("Komprimieren") { state.active = side; state.compress() }
            Divider()
            if !pane.isRemote {
                Button("Per E-Mail senden") { state.sendMail(items.map(\.url)) }
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }
            }
            Button("Pfad kopieren") { state.active = side; state.copyPath() }
            if items.count == 1, items[0].isFolderLike {
                Button("In neuem Tab öffnen") { pane.newTab(items[0].url) }
            }
            Divider()
            Button(pane.isRemote ? "Löschen" : "In den Papierkorb", role: .destructive) { state.active = side; state.askDelete() }
        } else {
            Button("Neuer Ordner") { state.active = side; state.sheet = .newFolder }
            Button("Einsetzen") { state.active = side; state.paste(move: false) }
            if !pane.isRemote {
                Button("Terminal hier öffnen") { state.active = side; state.openTerminal() }
            }
        }
    }
}

// MARK: - Tabs

struct TabStrip: View {
    @ObservedObject var pane: PaneModel
    let side: Side
    let isActive: Bool

    var body: some View {
        HStack(spacing: 3) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(pane.tabs) { tab in
                        let selected = tab.id == pane.activeTabID
                        HStack(spacing: 4) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(selected ? .white : side.accent)
                            Text(pane.title(for: tab.url))
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                            if pane.tabs.count > 1 {
                                Button {
                                    pane.closeTab(tab.id)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .foregroundStyle(selected ? .white : .primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6).fill(
                                selected
                                ? AnyShapeStyle(LinearGradient(colors: [side.accent, side.accent2].map { isActive ? $0 : $0.opacity(0.55) },
                                                               startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Color.gray.opacity(0.12))
                            )
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { pane.selectTab(tab.id) }
                    }
                }
            }
            Button { pane.newTab() } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(side.accent)
            }
            .buttonStyle(.plain)
            .help("Neuer Tab")
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 3)
    }
}

// MARK: - Pfad-Kopf

struct PathHeader: View {
    @ObservedObject var pane: PaneModel
    let side: Side
    let isActive: Bool

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Section("Favoriten") {
                    ForEach(Places.favorites, id: \.url) { p in
                        Button { pane.navigate(to: p.url) } label: { Label(p.name, systemImage: p.symbol) }
                    }
                }
                Section("Laufwerke") {
                    ForEach(Places.volumes, id: \.url) { p in
                        Button { pane.navigate(to: p.url) } label: { Label(p.name, systemImage: p.symbol) }
                    }
                }
            } label: {
                Label(pane.volumeName.isEmpty ? "Laufwerk" : pane.volumeName, systemImage: "internaldrive.fill")
                    .font(.system(size: 11, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .tint(side.accent)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    let parts = pane.breadcrumb()
                    ForEach(Array(parts.enumerated()), id: \.offset) { idx, part in
                        if idx > 0 {
                            Image(systemName: "chevron.compact.right").font(.system(size: 10)).foregroundStyle(.tertiary)
                        }
                        Button(part.name) { pane.navigate(to: part.url) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: idx == parts.count - 1 ? .bold : .regular))
                            .foregroundStyle(idx == parts.count - 1 ? AnyShapeStyle(side.accent) : AnyShapeStyle(.primary))
                            .padding(.horizontal, 3)
                    }
                }
            }
            .defaultScrollAnchor(.trailing)

            HStack(spacing: 3) {
                Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(.secondary)
                TextField("Filter", text: $pane.filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .frame(width: 90)
                if !pane.filter.isEmpty {
                    Button { pane.filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.12)))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isActive ? side.accent.opacity(0.10) : Color.clear)
    }
}

// MARK: - Statuszeile

struct StatusLine: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var pane: PaneModel
    let side: Side
    let isActive: Bool

    var body: some View {
        let sel = pane.selectedItems
        let total = pane.items.filter { !$0.isParent }.count
        let selSize = sel.filter { !$0.isFolderLike }.reduce(Int64(0)) { $0 + $1.size }
        HStack(spacing: 10) {
            Circle().fill(isActive ? side.accent : .gray.opacity(0.4)).frame(width: 7, height: 7)
            Text("\(sel.count) von \(total) ausgewählt")
            if selSize > 0 {
                Text(ByteCountFormatter.string(fromByteCount: selSize, countStyle: .file))
                    .foregroundStyle(side.accent)
            }
            Spacer()
            if pane.isRemote {
                Image(systemName: "network").foregroundStyle(.blue)
                Text("Verbunden: \(pane.volumeName)")
                Button("Trennen") {
                    RemoteRegistry.shared.disconnect(pane.currentURL)
                    pane.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            } else if NetworkLogin.isNetworkVolume(pane.currentURL) {
                Image(systemName: "network").foregroundStyle(.orange)
                Text(pane.volumeName)
                Button("Als Benutzer anmelden…") {
                    state.active = side
                    state.networkLogin(for: pane.currentURL)
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
                .help("Mit Name und Passwort anmelden und eine andere Freigabe öffnen, z. B. den Benutzerordner")
            } else {
                Image(systemName: "internaldrive").foregroundStyle(.secondary)
                Text("\(ByteCountFormatter.string(fromByteCount: pane.freeSpace, countStyle: .file)) frei")
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.gray.opacity(0.08))
    }
}

/// Symbol oder Vorschaubild (Bilder, PDFs …) einer Datei
struct Thumb: View {
    let item: FileItem
    let size: CGFloat
    let tint: Color
    @State private var image: NSImage?

    var body: some View {
        Group {
            if item.isParent {
                Image(systemName: "arrow.turn.left.up")
                    .font(.system(size: size * 0.6, weight: .semibold))
                    .foregroundStyle(tint)
            } else {
                Image(nsImage: image ?? IconCache.icon(for: item))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
        .task(id: item.url) {
            guard size > 20, item.url.isFileURL, !item.isFolderLike else { return }
            let req = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: size, height: size),
                                                   scale: 2, representationTypes: .thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
                image = rep.nsImage
            }
        }
    }
}


/// Meldet Mausklicks in diesen Bereich, ohne sie abzufangen, und startet das Hinausziehen von Dateien
/// aus der Liste selbst (die SwiftUI-Tabelle tut es nicht zuverlässig).
struct MouseDownDetector: NSViewRepresentable {
    let onMouseDown: () -> Void
    /// Zeile der Liste → Dateien, die gezogen werden sollen (leer = nichts ziehen)
    var dragURLs: (Int) -> [URL] = { _ in [] }

    func makeNSView(context: Context) -> DetectorView {
        let v = DetectorView()
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ v: DetectorView, context: Context) {
        v.onMouseDown = onMouseDown
        v.dragURLs = dragURLs
    }

    final class DetectorView: NSView, NSDraggingSource {
        var onMouseDown: (() -> Void)?
        var dragURLs: ((Int) -> [URL])?
        private var monitor: Any?
        private var downEvent: NSEvent?
        private var downRow: Int?
        private var dragging = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        private func handle(_ event: NSEvent) {
            guard let w = window, event.window === w else { return }
            switch event.type {
            case .leftMouseDown, .rightMouseDown:
                downEvent = nil; downRow = nil; dragging = false
                let p = convert(event.locationInWindow, from: nil)
                guard bounds.contains(p) else { return }
                onMouseDown?()
                guard event.type == .leftMouseDown,
                      let table = tableView(at: event.locationInWindow) else { return }
                let row = table.row(at: table.convert(event.locationInWindow, from: nil))
                if row >= 0 { downEvent = event; downRow = row; watchForDrag() }
            case .leftMouseDragged:
                guard !dragging, let down = downEvent, let row = downRow else { return }
                let dx = event.locationInWindow.x - down.locationInWindow.x
                let dy = event.locationInWindow.y - down.locationInWindow.y
                guard dx * dx + dy * dy > 25 else { return }
                let urls = dragURLs?(row) ?? []
                guard !urls.isEmpty else { downEvent = nil; return }
                dragging = true
                startDrag(urls, from: down)
            default:
                downEvent = nil; downRow = nil
            }
        }

        /// Die Liste verarbeitet das Ziehen in einer eigenen Schleife und gibt die Bewegungen nicht weiter.
        /// Deshalb Maus beobachten: Taste noch gedrückt und 5 Punkte bewegt → Ziehen starten.
        private var watchTimer: Timer?
        private func watchForDrag() {
            watchTimer?.invalidate()
            let startScreen = NSEvent.mouseLocation
            let t = Timer(timeInterval: 0.02, repeats: true) { [weak self] t in
                guard let self, let down = self.downEvent, let row = self.downRow, !self.dragging else { t.invalidate(); return }
                if NSEvent.pressedMouseButtons & 1 == 0 { t.invalidate(); self.downEvent = nil; return }
                let p = NSEvent.mouseLocation
                let dx = p.x - startScreen.x, dy = p.y - startScreen.y
                guard dx * dx + dy * dy > 25 else { return }
                t.invalidate()
                let urls = self.dragURLs?(row) ?? []
                guard !urls.isEmpty else { self.downEvent = nil; return }
                self.dragging = true
                self.startDrag(urls, from: down)
            }
            RunLoop.main.add(t, forMode: .common)
            watchTimer = t
        }

        private func tableView(at windowPoint: NSPoint) -> NSTableView? {
            guard let content = window?.contentView else { return nil }
            var v = content.hitTest(content.convert(windowPoint, from: nil))
            while let cur = v {
                if let t = cur as? NSTableView { return t }
                v = cur.superview
            }
            return nil
        }

        private func startDrag(_ urls: [URL], from event: NSEvent) {
            let start = convert(event.locationInWindow, from: nil)
            let items: [NSDraggingItem] = urls.enumerated().map { i, url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                let off = CGFloat(min(i, 4)) * 6
                item.setDraggingFrame(NSRect(x: start.x - 16 + off, y: start.y - 16 - off, width: 32, height: 32), contents: icon)
                return item
            }
            let session = beginDraggingSession(with: items, event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy   // immer nur kopieren, Original bleibt
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false; downEvent = nil; downRow = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // Klicks gehen durch
    }
}
