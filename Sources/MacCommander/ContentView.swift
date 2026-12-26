import SwiftUI
import QuickLook

extension Side {
    var accent: Color { self == .left ? Color(red: 0.16, green: 0.47, blue: 0.98) : Color(red: 1.0, green: 0.45, blue: 0.10) }
    var accent2: Color { self == .left ? Color(red: 0.36, green: 0.30, blue: 0.95) : Color(red: 0.98, green: 0.25, blue: 0.45) }
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var access = FullDiskAccess.shared

    var body: some View {
        VStack(spacing: 0) {
            ToolbarStrip()
            Divider()
            HSplitView {
                PaneView(pane: state.left, side: .left)
                    .frame(minWidth: 380)
                PaneView(pane: state.right, side: .right)
                    .frame(minWidth: 380)
            }
            .padding(6)
            .sheet(isPresented: $access.showSetup) { AccessSetupView().environmentObject(state) }
            FunctionKeyBar()
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            state.installKeyMonitor()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { FullDiskAccess.shared.checkAtLaunch() }
        }
        .sheet(isPresented: $state.showConnections) {
            ConnectionsView().environmentObject(state)
        }
        .sheet(item: $state.sheet) { kind in
            SheetView(kind: kind).environmentObject(state)
        }
        .overlay {
            if let p = state.progress { ProgressOverlay(info: p) }
        }
        .quickLookPreview($state.quickLookURL)
    }
}

// MARK: - Werkzeugleiste

struct ToolbarStrip: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 4) {
            // Schmales Fenster: erst enger zusammenrücken, dann seitlich schieben statt abschneiden
            ViewThatFits(in: .horizontal) {
                buttons(tight: false)
                buttons(tight: true)
                ScrollView(.horizontal, showsIndicators: true) { buttons(tight: true) }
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
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func buttons(tight: Bool) -> some View {
        HStack(spacing: tight ? 0 : 4) {
            ToolButton(symbol: "chevron.left.circle.fill", color: .blue, title: "Zurück", help: "Zurück (⌘[)") { state.activePane.goBack() }
            ToolButton(symbol: "chevron.right.circle.fill", color: .blue, title: "Vorwärts", help: "Vorwärts (⌘])") { state.activePane.goForward() }
            ToolButton(symbol: "arrow.up.circle.fill", color: .indigo, title: "Hoch", help: "Übergeordneter Ordner (⌫)") { state.activePane.goUp() }
            ToolButton(symbol: "house.circle.fill", color: .teal, title: "Home", help: "Benutzerordner") {
                state.activePane.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
            }
            ToolButton(symbol: "arrow.clockwise.circle.fill", color: .green, title: "Aktualisieren", help: "Aktualisieren (⌘R)") { state.refreshBoth() }
            Divider().frame(height: 34).padding(.horizontal, tight ? 1 : 4)
            ToolButton(symbol: state.showHidden ? "eye.circle.fill" : "eye.slash.circle.fill",
                       color: state.showHidden ? .purple : .gray, title: tight ? "Versteckte" : "Versteckte Dateien",
                       help: "Versteckte Dateien anzeigen (⌘⇧.)") { state.showHidden.toggle() }
            ToolButton(symbol: "plus.rectangle.on.rectangle", color: .mint, title: "Neuer Tab", help: "Neuer Tab (⌘T)") { state.activePane.newTab() }
            ToolButton(symbol: "arrow.left.arrow.right.circle.fill", color: .orange, title: "Tauschen", help: "Seiten tauschen (⌘U)") { state.swapPanes() }
            ToolButton(symbol: "equal.circle.fill", color: .yellow, title: "Gleich", help: "Gleiches Verzeichnis gegenüber (⌘=)") { state.mirrorPane() }
            Divider().frame(height: 34).padding(.horizontal, tight ? 1 : 4)
            ToolButton(symbol: "folder.badge.plus", color: .yellow, title: "Ordner", help: "Neuer Ordner (F7)") { state.sheet = .newFolder }
            ToolButton(symbol: "printer.fill", color: .blue, title: "Drucken", help: "Auswahl drucken (⌘P)") { state.printFiles(state.activePane.selectedURLs) }
            ToolButton(symbol: "doc.zipper", color: .brown, title: "ZIP", help: "Komprimieren (⌘⇧K)") { state.compress() }
            ToolButton(symbol: "terminal.fill", color: .primary, title: "Terminal", help: "Terminal hier (⌥⌘T)") { state.openTerminal() }
            ToolButton(symbol: "magnifyingglass.circle.fill", color: .pink, title: "Finder", help: "Im Finder zeigen (⌘⇧R)") { state.revealInFinder() }
            ToolButton(symbol: "link.circle.fill", color: .cyan, title: "Pfad", help: "Pfad kopieren (⌥⌘C)") { state.copyPath() }
            Divider().frame(height: 34).padding(.horizontal, tight ? 1 : 4)
            ViewModeControl(pane: state.activePane)
            ToolButton(symbol: "server.rack", color: .indigo, title: "Verbindungen", help: "FTP, SFTP, SMB, WebDAV (⌘K)") { state.showConnections = true }
            HideSwitch(pane: state.activePane)
            ToolButton(symbol: "info.circle.fill", color: .blue, title: "Info", help: "Informationen zur Auswahl (⌘I)") { state.showInfo() }
        }
        .environment(\.tightToolbar, tight)
        .fixedSize()
    }
}

private struct TightToolbarKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Symbolleiste mit wenig Abstand (schmales Fenster)
    var tightToolbar: Bool {
        get { self[TightToolbarKey.self] }
        set { self[TightToolbarKey.self] = newValue }
    }
}

struct ToolButton: View {
    let symbol: String
    let color: Color
    var title: String = ""
    let help: String
    let action: () -> Void
    @State private var hover = false
    @Environment(\.tightToolbar) private var tight

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(color)
                    .frame(height: 22)
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: tight ? 34 : 46)
            .padding(.horizontal, tight ? 2 : 3)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7).fill(hover ? color.opacity(0.15) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

/// Darstellung der aktiven Seite: Liste mit Details, kurze Liste, Symbole
struct ViewModeControl: View {
    @ObservedObject var pane: PaneModel

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(ViewMode.allCases, id: \.self) { mode in
                    let on = pane.viewMode == mode
                    Button { pane.viewMode = mode } label: {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(on ? .white : .secondary)
                            .frame(width: 30, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6).fill(on
                                ? AnyShapeStyle(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Color.clear)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(mode.title)
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.gray.opacity(0.15)))
            Text("Ansicht").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}

/// Schalter „Verstecken“: macht die ausgewählte Datei / den Ordner unsichtbar oder wieder sichtbar
struct HideSwitch: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var pane: PaneModel

    private var items: [FileItem] { pane.selectedItems.filter { !$0.isRemote } }
    private var enabled: Bool { !items.isEmpty && !items.allSatisfy { $0.name.hasPrefix(".") } }

    var body: some View {
        VStack(spacing: 3) {
            Toggle("", isOn: Binding(
                get: { !items.isEmpty && items.allSatisfy(\.isHidden) },
                set: { state.setHidden($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .tint(.purple)
                .disabled(!enabled)
                .frame(height: 20)
            Text("Verstecken").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .help("Ausgewählte Datei/Ordner verstecken oder wieder einblenden")
    }
}

// MARK: - F-Tasten-Leiste

struct FunctionKeyBar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 6) {
            FKey(key: "F2", title: "Umbenennen", color: .purple) { state.askRename() }
            FKey(key: "F3", title: "Ansehen", color: .teal) { state.view() }
            FKey(key: "F4", title: "Bearbeiten", color: .indigo) { state.edit() }
            FKey(key: "F5", title: "Kopieren", color: .green) { state.askTransfer(move: false) }
            FKey(key: "F6", title: "Verschieben", color: .orange) { state.askTransfer(move: true) }
            FKey(key: "F7", title: "Neuer Ordner", color: Color(red: 0.95, green: 0.72, blue: 0.0)) { state.sheet = .newFolder }
            FKey(key: "F8", title: "Löschen", color: .red) { state.askDelete() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct FKey: View {
    let key: String
    let title: String
    let color: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(key)
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(color.opacity(hover ? 0.25 : 0.12))
            )
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(color.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Fortschritt

struct ProgressOverlay: View {
    @EnvironmentObject var state: AppState
    let info: ProgressInfo

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                Text(info.title).font(.headline)
                Text(info.current).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if info.total > 1 {
                    ProgressView(value: Double(info.done), total: Double(info.total))
                        .tint(.green)
                    Text("\(info.done) von \(info.total)").font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                HStack {
                    Spacer()
                    Button("Abbrechen") { state.cancelOperation() }
                }
            }
            .padding(20)
            .frame(width: 380)
            .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
            .shadow(radius: 20)
        }
    }
}

enum AppInfo {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }
    static var versionText: String { "Version \(version) (Build \(build))" }
}
