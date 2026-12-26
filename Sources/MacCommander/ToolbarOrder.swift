import SwiftUI

/// Alles, was in der Symbolleiste steht. Reihenfolge der Fälle = Reihenfolge ab Werk.
enum ToolItem: String, CaseIterable {
    case back, forward, up, home, refresh
    case line1, hidden, newTab, swap, mirror
    case line2, newFolder, print, zip, terminal, finder, path
    case line3, viewMode, connections, hide, info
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

/// Die Symbole selbst: anklicken = ausführen, mit gedrückter Maustaste ziehen = verschieben.
struct ToolbarRow: View {
    @EnvironmentObject var state: AppState
    let tight: Bool
    @AppStorage(ToolbarOrder.key) private var saved = ""
    @State private var frames: [ToolItem: CGRect] = [:]
    @State private var dragged: ToolItem?
    @State private var offset: CGFloat = 0
    @State private var slot: Int?

    private var order: [ToolItem] { ToolbarOrder.parse(saved) }

    var body: some View {
        HStack(spacing: tight ? 0 : 4) {
            ForEach(order, id: \.self) { item in
                content(item)
                    .contentShape(Rectangle())
                    .opacity(dragged == item ? 0.6 : 1)
                    .offset(x: dragged == item ? offset : 0)
                    // nach dem Verschieben (offset) gemessen: der feste Platz, nicht der gezogene
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("toolbar")) } action: { frames[item] = $0 }
                    .zIndex(dragged == item ? 1 : 0)
                    .highPriorityGesture(drag(item))
            }
        }
        .overlay(alignment: .topLeading) {
            if let x = markerX {
                Capsule().fill(Color.accentColor).frame(width: 3, height: 42).offset(x: x - 1.5)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(.named("toolbar"))
        .contextMenu {
            Text("Symbole mit der Maus ziehen, um sie zu verschieben")
            Button("Ursprüngliche Reihenfolge") { withAnimation { saved = "" } }
                .disabled(saved.isEmpty)
        }
        .environment(\.tightToolbar, tight)
        .fixedSize()
    }

    private func drag(_ item: ToolItem) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("toolbar"))
            .onChanged { g in
                dragged = item
                offset = g.translation.width
                slot = order.filter { (frames[$0]?.midX ?? 0) < g.location.x }.count
            }
            .onEnded { _ in
                let target = slot
                withAnimation(.easeOut(duration: 0.15)) {
                    if let target { saved = ToolbarOrder.text(ToolbarOrder.move(item, toSlot: target, in: order)) }
                    dragged = nil; offset = 0; slot = nil
                }
            }
    }

    /// Blauer Strich: hier landet das gezogene Symbol. Kein Strich, wenn es an seinem Platz bliebe.
    private var markerX: CGFloat? {
        guard let dragged, let slot, let from = order.firstIndex(of: dragged), slot != from, slot != from + 1 else { return nil }
        if slot < order.count { return frames[order[slot]]?.minX }
        return order.last.flatMap { frames[$0]?.maxX }
    }

    private var separator: some View {
        Divider().frame(height: 34).padding(.horizontal, tight ? 1 : 4)
    }

    @ViewBuilder
    private func content(_ item: ToolItem) -> some View {
        switch item {
        case .line1, .line2, .line3: separator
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
            ToolButton(symbol: "link.circle.fill", color: .cyan, title: "Pfad", help: "Pfad kopieren (⌥⌘C)") { state.copyPath() }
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
