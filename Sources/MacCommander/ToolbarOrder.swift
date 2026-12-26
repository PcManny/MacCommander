import SwiftUI

/// Alles, was in der Symbolleiste steht. Reihenfolge der Fälle = Reihenfolge ab Werk.
enum ToolItem: String, CaseIterable {
    case back, forward, up, home, refresh
    case line1, hidden, newTab, swap, mirror
    case line2, newFolder, print, zip, terminal, finder, path, trash
    case line3, viewMode, connections, hide, info

    var isLine: Bool { self == .line1 || self == .line2 || self == .line3 }
}

/// Eigene Reihenfolge der Symbolleiste, gespeichert als Text („back,forward,…“).
enum ToolbarOrder {
    static let key = "toolbarOrder"

    static func parse(_ text: String) -> [ToolItem] {
        var order: [ToolItem] = []
        for item in text.split(separator: ",").compactMap({ ToolItem(rawValue: String($0)) }) where !order.contains(item) {
            order.append(item)
        }
        guard !order.isEmpty else { return ToolItem.allCases }
        // Symbole, die mit einer neuen Version dazukommen, hinter ihren Nachbarn ab Werk stellen
        for (i, item) in ToolItem.allCases.enumerated() where !order.contains(item) {
            let place = i == 0 ? 0 : (order.firstIndex(of: ToolItem.allCases[i - 1]) ?? order.count - 1) + 1
            order.insert(item, at: place)
        }
        return order
    }

    static func text(_ order: [ToolItem]) -> String { order.map(\.rawValue).joined(separator: ",") }

    /// `slot` = Lücke in der bisherigen Reihenfolge (0 = ganz links)
    static func move(_ item: ToolItem, toSlot slot: Int, in order: [ToolItem]) -> [ToolItem] {
        guard let from = order.firstIndex(of: item) else { return order }
        var new = order
        new.remove(at: from)
        new.insert(item, at: min(max(slot > from ? slot - 1 : slot, 0), new.count))
        return new
    }
}

/// Zustand der Symbolleiste. Bewusst getrennt von AppState, damit das Ziehen die Dateilisten nicht neu zeichnet.
@MainActor
final class ToolbarModel: ObservableObject {
    static let shared = ToolbarModel()
    private static let hiddenKey = "toolbarHidden"

    @Published private(set) var order: [ToolItem]
    @Published private(set) var removed: Set<ToolItem>
    /// „Symbolleiste anpassen …“ ist offen
    @Published var customizing = false
    @Published var drag: Drag?
    /// Plätze der Symbole in der Leiste, nur zum Rechnen beim Ziehen
    var frames: [ToolItem: CGRect] = [:]
    var barHeight: CGFloat = 55

    struct Drag { var item: ToolItem; var location: CGPoint }

    init() {
        let d = UserDefaults.standard
        order = ToolbarOrder.parse(d.string(forKey: ToolbarOrder.key) ?? "")
        removed = Set((d.string(forKey: Self.hiddenKey) ?? "").split(separator: ",").compactMap { ToolItem(rawValue: String($0)) })
    }

    var visible: [ToolItem] { order.filter { !removed.contains($0) } }
    var available: [ToolItem] { ToolItem.allCases.filter { removed.contains($0) } }
    var isOriginal: Bool { order == ToolItem.allCases && removed.isEmpty }

    func remove(_ item: ToolItem) { removed.insert(item); save() }
    func add(_ item: ToolItem) { removed.remove(item); save() }
    func reset() { order = ToolItem.allCases; removed = []; save() }

    /// `slot` = Lücke zwischen den sichtbaren Symbolen
    func place(_ item: ToolItem, atVisibleSlot slot: Int) {
        let shown = visible
        let full: Int
        if slot < shown.count {
            full = order.firstIndex(of: shown[max(slot, 0)])!
        } else {
            full = (shown.last.flatMap { order.firstIndex(of: $0) } ?? order.count - 1) + 1
        }
        order = ToolbarOrder.move(item, toSlot: full, in: order)
        removed.remove(item)
        save()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(order == ToolItem.allCases ? nil : ToolbarOrder.text(order), forKey: ToolbarOrder.key)
        d.set(removed.isEmpty ? nil : ToolbarOrder.text(available), forKey: Self.hiddenKey)
    }

    // MARK: Ziehen

    private func inBar(_ p: CGPoint) -> Bool { p.y < barHeight + 12 }

    /// Lücke unter dem Mauszeiger; nil = außerhalb der Leiste
    var slot: Int? {
        guard let drag, !customizing || inBar(drag.location) else { return nil }
        return visible.filter { (frames[$0]?.midX ?? 0) < drag.location.x }.count
    }

    /// Blauer Strich: hier landet das Symbol. Kein Strich, wenn es an seinem Platz bliebe.
    var markerX: CGFloat? {
        guard let drag, let slot else { return nil }
        let shown = visible
        if let from = shown.firstIndex(of: drag.item), slot == from || slot == from + 1 { return nil }
        if slot < shown.count { return frames[shown[slot]]?.minX }
        return shown.last.flatMap { frames[$0]?.maxX } ?? 12
    }

    func endDrag() {
        guard let drag else { return }
        if let slot { place(drag.item, atVisibleSlot: slot) } else if visible.contains(drag.item) { remove(drag.item) }
        self.drag = nil
    }

    func gesture(_ item: ToolItem) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("toolbar"))
            .onChanged { [self] g in drag = Drag(item: item, location: g.location) }
            .onEnded { [self] _ in withAnimation(.easeOut(duration: 0.15)) { endDrag() } }
    }
}

private struct ItemFrames: PreferenceKey {
    static var defaultValue: [ToolItem: CGRect] { [:] }
    static func reduce(value: inout [ToolItem: CGRect], nextValue: () -> [ToolItem: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Symbolleiste oben: anklicken = ausführen, ziehen = verschieben, Rechtsklick = anpassen.
struct ToolbarStrip: View {
    @ObservedObject private var model = ToolbarModel.shared

    var body: some View {
        VStack(spacing: 0) {
            bar
            if model.customizing { ToolbarPalette(model: model) }
        }
        .onPreferenceChange(ItemFrames.self) { new in MainActor.assumeIsolated { model.frames = new } }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let x = model.markerX {
                    Capsule().fill(Color.accentColor).frame(width: 3, height: 48).offset(x: x - 1.5, y: 6)
                }
                if let d = model.drag {
                    ToolItemView(item: d.item, tight: false).fixedSize().opacity(0.8)
                        .position(d.location)
                }
            }
            .allowsHitTesting(false)
        }
        .coordinateSpace(.named("toolbar"))
        .zIndex(1)
    }

    private var bar: some View {
        HStack(spacing: 4) {
            // Schmales Fenster: erst enger zusammenrücken, dann seitlich schieben statt abschneiden
            ViewThatFits(in: .horizontal) {
                ToolbarRow(model: model, tight: false)
                ToolbarRow(model: model, tight: true)
                ScrollView(.horizontal, showsIndicators: true) { ToolbarRow(model: model, tight: true) }
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(AppInfo.versionText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(LinearGradient(colors: [.purple, .pink, .orange],
                                                              startPoint: .leading, endPoint: .trailing)))
                    .help("MacCommander \(AppInfo.versionText)")
                Text("Tab ⇥ wechselt die Seite")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            .layoutPriority(1)
        }
        .frame(minHeight: 48)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.barHeight = $0 }
        .contextMenu {
            Button("Symbolleiste anpassen …") { model.customizing = true }
            Button("Ursprüngliche Symbolleiste") { withAnimation { model.reset() } }
                .disabled(model.isOriginal)
        }
    }
}

private struct ToolbarRow: View {
    @ObservedObject var model: ToolbarModel
    let tight: Bool

    var body: some View {
        HStack(spacing: tight ? 0 : 4) {
            ForEach(model.visible, id: \.self) { item in
                ToolItemView(item: item, tight: tight)
                    .allowsHitTesting(!model.customizing)   // beim Anpassen nichts auslösen
                    .contentShape(Rectangle())
                    .background(GeometryReader { g in
                        Color.clear.preference(key: ItemFrames.self, value: [item: g.frame(in: .named("toolbar"))])
                    })
                    .overlay(alignment: .topTrailing) {
                        if model.customizing {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 11))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .red)
                                .allowsHitTesting(false)
                        }
                    }
                    .opacity(model.drag?.item == item ? 0.25 : 1)
                    .highPriorityGesture(model.gesture(item))
                    .gesture(TapGesture().onEnded { withAnimation { model.remove(item) } }, including: model.customizing ? .all : .subviews)
            }
        }
        .fixedSize()
    }
}

/// Fläche unter der Leiste beim Anpassen: alle Symbole, die gerade nicht in der Leiste stehen.
private struct ToolbarPalette: View {
    @ObservedObject var model: ToolbarModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Symbolleiste anpassen").font(.headline)
            Text("Verschieben: Symbol in der Leiste ziehen. Entfernen: anklicken oder aus der Leiste herausziehen. Hinzufügen: unten anklicken oder nach oben ziehen.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.available.isEmpty {
                Text("Alle Symbole sind in der Leiste.").foregroundStyle(.secondary).frame(height: 50)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                    ForEach(model.available, id: \.self) { item in
                        VStack(spacing: 2) {
                            ToolItemView(item: item, tight: false).allowsHitTesting(false)
                            if item.isLine { Text("Trennstrich").font(.system(size: 10)).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.12)))
                        .contentShape(Rectangle())
                        .opacity(model.drag?.item == item ? 0.25 : 1)
                        .onTapGesture { withAnimation { model.add(item) } }
                        .highPriorityGesture(model.gesture(item))
                    }
                }
            }
            HStack {
                Button("Ursprüngliche Symbolleiste") { withAnimation { model.reset() } }
                    .disabled(model.isOriginal)
                Spacer()
                Button("Fertig") { model.customizing = false }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .background(.regularMaterial)
    }
}

/// Ein Symbol der Leiste mit Text darunter
struct ToolItemView: View {
    @EnvironmentObject var state: AppState
    let item: ToolItem
    let tight: Bool

    var body: some View {
        content.environment(\.tightToolbar, tight)
    }

    @ViewBuilder
    private var content: some View {
        switch item {
        case .line1, .line2, .line3:
            Divider().frame(height: 38).padding(.horizontal, tight ? 1 : 4)
        case .back:
            ToolButton(symbol: "chevron.left.circle.fill", color: .blue, title: "Zurück", help: "Zurück (⌘[)") { state.activePane.goBack() }
        case .forward:
            ToolButton(symbol: "chevron.right.circle.fill", color: .blue, title: "Vorwärts", help: "Vorwärts (⌘])") { state.activePane.goForward() }
        case .up:
            ToolButton(symbol: "arrow.up.circle.fill", color: .indigo, title: "Hoch", help: "Übergeordneter Ordner (⌫)") { state.activePane.goUp() }
        case .home:
            ToolButton(symbol: "house.circle.fill", color: .teal, title: "Home", help: "Benutzerordner") {
                state.activePane.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
            }
        case .refresh:
            ToolButton(symbol: "arrow.clockwise.circle.fill", color: .green, title: "Aktualisieren", help: "Aktualisieren (⌘R)") { state.refreshBoth() }
        case .hidden:
            ToolButton(symbol: state.showHidden ? "eye.circle.fill" : "eye.slash.circle.fill",
                       color: state.showHidden ? .purple : .gray, title: tight ? "Versteckte" : "Versteckte Dateien",
                       help: "Versteckte Dateien anzeigen (⌘⇧.)") { state.showHidden.toggle() }
        case .newTab:
            ToolButton(symbol: "plus.rectangle.on.rectangle", color: .mint, title: "Neuer Tab", help: "Neuer Tab (⌘T)") { state.activePane.newTab() }
        case .swap:
            ToolButton(symbol: "arrow.left.arrow.right.circle.fill", color: .orange, title: "Tauschen", help: "Seiten tauschen (⌘U)") { state.swapPanes() }
        case .mirror:
            ToolButton(symbol: "equal.circle.fill", color: .yellow, title: "Gleich", help: "Gleiches Verzeichnis gegenüber (⌘=)") { state.mirrorPane() }
        case .newFolder:
            ToolButton(symbol: "folder.badge.plus", color: .yellow, title: "Ordner", help: "Neuer Ordner (F7)") { state.sheet = .newFolder }
        case .print:
            ToolButton(symbol: "printer.fill", color: .blue, title: "Drucken", help: "Auswahl drucken (⌘P)") { state.printFiles(state.activePane.selectedURLs) }
        case .zip:
            ToolButton(symbol: "doc.zipper", color: .brown, title: "ZIP", help: "Komprimieren (⌘⇧K)") { state.compress() }
        case .terminal:
            ToolButton(symbol: "terminal.fill", color: .primary, title: "Terminal", help: "Terminal hier (⌥⌘T)") { state.openTerminal() }
        case .finder:
            ToolButton(symbol: "magnifyingglass.circle.fill", color: .pink, title: "Finder", help: "Im Finder zeigen (⌘⇧R)") { state.revealInFinder() }
        case .path:
            ToolButton(symbol: "link.circle.fill", color: .cyan, title: "Pfad kopieren", help: "Speicherort der Auswahl als Text kopieren (⌥⌘C)") { state.copyPath() }
        case .trash:
            ToolButton(symbol: "trash.fill", color: .red, title: "Löschen", help: "Auswahl löschen (F8)") { state.askDelete() }
        case .viewMode:
            ViewModeControl(pane: state.activePane)
        case .connections:
            ToolButton(symbol: "server.rack", color: .indigo, title: "Verbindungen", help: "FTP, SFTP, SMB, WebDAV (⌘K)") { state.showConnections = true }
        case .hide:
            HideSwitch(pane: state.activePane)
        case .info:
            ToolButton(symbol: "info.circle.fill", color: .blue, title: "Info", help: "Informationen zur Auswahl (⌘I)") { state.showInfo() }
        }
    }
}
