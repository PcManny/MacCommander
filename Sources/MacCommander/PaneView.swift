import QuickLookThumbnailing
import SwiftUI

struct PaneView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var pane: PaneModel
    let side: Side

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
        .background(MouseDownDetector(onMouseDown: { state.activateAfterClick(side) }, dragURL: { row in
            guard pane.viewMode == .details, row >= 0, row < pane.items.count else { return nil }
            let item = pane.items[row]
            return item.isParent || item.isRemote ? nil : item.url
        }, onReady: { pane.area = $0 }))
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
                    TagDot(item: item)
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
                    TableRow(item)
                }
            }
        }
        .modifier(PaneFocus(state: state, side: side))
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: URL.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            state.activate(side)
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
                state.activate(side)
            }
            state.previewFollowsSelection(of: pane)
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
                            state.activate(side)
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
        return ScrollViewReader { proxy in ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: icons ? 8 : 1) {
                ForEach(pane.items) { item in
                    gridItem(item, icons: icons)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pane.gridWidth = $0 }
            .padding(6)
        }
        .onAppear { pane.scrollGrid = { proxy.scrollTo($0) } }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture { state.activate(side) }
    }

    @ViewBuilder
    private func gridItem(_ item: FileItem, icons: Bool) -> some View {
        let cell = gridCell(item, icons: icons)
            .contentShape(Rectangle())
            .onTapGesture { click(item) }
            .contextMenu { LazyMenu { contextMenu(for: pane.selection.contains(item.id) ? pane.selection : [item.id]) } }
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
                    .overlay(alignment: .bottomTrailing) { TagDot(item: item) }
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
                TagDot(item: item)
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
        state.activate(side)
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

    /// Rechtsklick markiert eine Datei nicht von selbst. Ohne diesen Schritt träfe der Befehl die zuvor markierte Datei.
    private func use(_ ids: Set<URL>) {
        state.activate(side)
        if pane.selection != ids { pane.selection = ids }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<URL>) -> some View {
        let items = pane.items.filter { ids.contains($0.id) && !$0.isParent }
        if !items.isEmpty {
            Button("Öffnen") {
                items.forEach { pane.open($0) }
            }
            Button("Ansehen") { use(ids); state.view() }
            Button("Informationen") { use(ids); state.showInfo() }
            Divider()
            if !pane.isRemote {
                Button("Kopieren") { state.copyToPasteboard(items.map(\.url)) }
                Button("Einsetzen") { state.activate(side); state.paste(move: false) }
                Divider()
            }
            Button("Kopieren nach gegenüber") { use(ids); state.askTransfer(move: false) }
            Button("Verschieben nach gegenüber") { use(ids); state.askTransfer(move: true) }
            Button("Umbenennen") { use(ids); state.askRename() }
            Button("Komprimieren") { use(ids); state.compress() }
            Divider()
            if !pane.isRemote {
                if items.contains(where: { !$0.isFolderLike }) {
                    Button("Drucken") { state.printFiles(items.map(\.url)) }
                }
                Menu("Farbe (Tag)") {
                    ForEach(TagColor.allCases) { tag in
                        Button { state.setTag(tag, on: items.map(\.url)) } label: {
                            Label { Text(tag.name) } icon: { Image(nsImage: tag.dot) }
                        }
                    }
                    Divider()
                    Button("Keine Farbe") { state.setTag(nil, on: items.map(\.url)) }
                }
                Button("Teilen …") { Sharing.show(items.map(\.url)) }
                Button("Per E-Mail senden") { state.sendMail(items.map(\.url)) }
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }
            }
            Button("Pfad kopieren") { use(ids); state.copyPath() }
            if items.count == 1, items[0].isFolderLike {
                Button("In neuem Tab öffnen") { pane.newTab(items[0].url) }
            }
            Divider()
            Button(pane.isRemote ? "Löschen" : "In den Papierkorb", role: .destructive) { use(ids); state.askDelete() }
        } else {
            Button("Neuer Ordner") { state.activate(side); state.sheet = .newFolder }
            Button("Einsetzen") { state.activate(side); state.paste(move: false) }
            if !pane.isRemote {
                Button("Terminal hier öffnen") { state.activate(side); state.openTerminal() }
            }
        }
    }
}

/// Hält Tastaturfokus und aktive Seite im Gleichschritt. Bewusst ein eigener Baustein: Läge der Fokus in
/// ContentView, würde jeder Seitenwechsel beide Listen mitten im Klick neu zeichnen und den Klick verschlucken.
private struct PaneFocus: ViewModifier {
    @ObservedObject var state: AppState
    let side: Side
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onChange(of: focused) { _, now in
                if now { state.activateAfterClick(side) }
            }
            .onChange(of: state.active) { _, active in
                if active == side, !focused { focused = true }
            }
            .onAppear {
                DispatchQueue.main.async { if state.active == side { focused = true } }
            }
    }
}

/// Baut den Inhalt eines Kontextmenüs erst beim Öffnen auf, nicht bei jedem Klick für jede sichtbare Datei.
private struct LazyMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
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
        let total = pane.items.count - (pane.items.first?.isParent == true ? 1 : 0)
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
                    state.activate(side)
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


/// Meldet Mausklicks in diesen Bereich, ohne sie abzufangen (eine SwiftUI-Geste würde Drag & Drop blockieren),
/// und schaltet in der Liste das normale Ziehen von macOS ein (die SwiftUI-Liste liefert selbst keine Dateien).
/// Klicks werden nicht verändert – Markieren, Doppelklick usw. macht die Liste wie gewohnt selbst.
struct MouseDownDetector: NSViewRepresentable {
    let onMouseDown: () -> Void
    /// Zeile der Liste → Datei, die beim Ziehen mitgeht (nil = Zeile nicht ziehbar)
    var dragURL: (Int) -> URL? = { _ in nil }
    var onReady: (DetectorView) -> Void = { _ in }
    /// Stelle des letzten Rechtsklicks im Fenster (dort erscheint das Teilen-Menü)
    static var lastRightClick: NSPoint?

    func makeNSView(context: Context) -> DetectorView {
        let v = DetectorView()
        updateNSView(v, context: context)
        onReady(v)
        return v
    }

    func updateNSView(_ v: DetectorView, context: Context) {
        v.onMouseDown = onMouseDown
        v.dragURL = dragURL
    }

    final class DetectorView: NSView {
        var onMouseDown: (() -> Void)?
        var dragURL: ((Int) -> URL?)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        private func handle(_ event: NSEvent) {
            guard let w = window, event.window === w,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            if event.type == .rightMouseDown { MouseDownDetector.lastRightClick = event.locationInWindow }
            onMouseDown?()
            if let table = tableView(at: event.locationInWindow) {
                TableDragSupport.enable(table) { [weak self] row in self?.dragURL?(row) }
            }
        }

        /// Die Dateiliste dieser Seite
        var table: NSTableView? {
            func tables(_ v: NSView) -> [NSTableView] { (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap(tables) }
            let here = convert(bounds, to: nil)
            return window?.contentView.map(tables)?.first { t in
                let r = t.convert(t.visibleRect, to: nil)
                return here.contains(NSPoint(x: r.midX, y: r.midY))
            }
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

        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // Klicks gehen durch
    }
}

/// Bringt der SwiftUI-Liste (intern eine NSOutlineView) das Ziehen von Dateien bei:
/// Die Tabelle darf Zeilen ziehen, und ihre Datenquelle liefert pro Zeile die Datei-URL.
/// Den Rest (auch mehrere markierte Zeilen) erledigt macOS. Es wird immer nur kopiert.
enum TableDragSupport {
    private static var providers: [ObjectIdentifier: (Int) -> URL?] = [:]
    private static var patched = Set<ObjectIdentifier>()

    static func url(_ table: NSTableView, row: Int) -> URL? {
        row >= 0 ? providers[ObjectIdentifier(table)]?(row) : nil
    }

    static func enable(_ table: NSTableView, provider: @escaping (Int) -> URL?) {
        providers[ObjectIdentifier(table)] = provider
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.verticalMotionCanBeginDrag = true

        // Tabelle: Ziehen erlauben, wenn alle betroffenen Zeilen Dateien sind
        let tcls: AnyClass = type(of: table)
        if !patched.contains(ObjectIdentifier(tcls)) {
            patched.insert(ObjectIdentifier(tcls))
            let sel = #selector(NSTableView.canDragRows(with:at:))
            let block: @convention(block) (NSTableView, IndexSet, NSPoint) -> Bool = { tv, rows, _ in
                !rows.isEmpty && rows.allSatisfy { TableDragSupport.url(tv, row: $0) != nil }
            }
            let imp = imp_implementationWithBlock(block)
            if !class_addMethod(tcls, sel, imp, "B@:@{CGPoint=dd}"), let m = class_getInstanceMethod(tcls, sel) {
                method_setImplementation(m, imp)
            }
        }

        // Datenquelle: Datei-URL je Zeile liefern
        guard let ds = table.dataSource as? NSObject else { return }
        let cls: AnyClass = type(of: ds)
        guard !patched.contains(ObjectIdentifier(cls)) else { return }
        patched.insert(ObjectIdentifier(cls))
        if table is NSOutlineView {
            let sel = #selector(NSOutlineViewDataSource.outlineView(_:pasteboardWriterForItem:))
            let block: @convention(block) (AnyObject, NSOutlineView, AnyObject) -> NSPasteboardWriting? = { _, ov, item in
                TableDragSupport.url(ov, row: ov.row(forItem: item)).map { $0 as NSURL }
            }
            let imp = imp_implementationWithBlock(block)
            if !class_addMethod(cls, sel, imp, "@@:@@"), let m = class_getInstanceMethod(cls, sel) {
                method_setImplementation(m, imp)
            }
        } else {
            let sel = #selector(NSTableViewDataSource.tableView(_:pasteboardWriterForRow:))
            let block: @convention(block) (AnyObject, NSTableView, Int) -> NSPasteboardWriting? = { _, tv, row in
                TableDragSupport.url(tv, row: row).map { $0 as NSURL }
            }
            let imp = imp_implementationWithBlock(block)
            if !class_addMethod(cls, sel, imp, "@@:@q"), let m = class_getInstanceMethod(cls, sel) {
                method_setImplementation(m, imp)
            }
        }
    }
}
