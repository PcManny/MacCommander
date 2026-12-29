import SwiftUI

@main
struct MacCommanderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    init() { PrivilegedHelper.runIfRequested() }

    var body: some Scene {
        Window("MacCommander", id: "main") {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 960, minHeight: 520)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    state.saveState()
                }
        }
        .defaultSize(width: 1360, height: 820)
        .commands { AppCommands(state: state) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct AppCommands: Commands {
    @ObservedObject var state: AppState

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Neuer Tab") { state.activePane.newTab() }
                .keyboardShortcut("t")
            Button("Tab schließen") { state.activePane.closeCurrentTab() }
                .keyboardShortcut("w", modifiers: [.command, .option])
            Button("Nächster Tab") { state.activePane.selectNextTab() }
                .keyboardShortcut(.tab, modifiers: [.control])
            Divider()
            Button("Neuer Ordner (F7)") { state.sheet = .newFolder }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .printItem) {
            Button("Drucken") { state.printFiles(state.activePane.selectedURLs) }
                .keyboardShortcut("p")
        }

        CommandMenu("Dateien") {
            Button("Vorschau (F3 / Leertaste)") { state.view() }
            Button("Bearbeiten (F4)") { state.edit() }
            Divider()
            Button("Kopieren (F5)") { state.askTransfer(move: false) }
            Button("Verschieben (F6)") { state.askTransfer(move: true) }
            Button("Umbenennen (F2)") { state.askRename() }
            Button("In den Papierkorb (F8)") { state.askDelete() }
            Divider()
            Button("Informationen (⌘I)") { state.showInfo() }
            Button("Verbindungen (FTP, SFTP, SMB) … (⌘K)") { state.showConnections = true }
            Divider()
            Button("Komprimieren (ZIP)") { state.compress() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Pfad kopieren") { state.copyPath() }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Im Finder zeigen") { state.revealInFinder() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Per E-Mail senden") { state.sendMail(state.activePane.selectedURLs) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandMenu("Darstellung") {
            Picker("Darstellung", selection: Binding(get: { state.activePane.viewMode },
                                                     set: { state.activePane.viewMode = $0 })) {
                ForEach(ViewMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Versteckte Dateien zeigen", isOn: $state.showHidden)
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Aktualisieren") { state.refreshBoth() }
                .keyboardShortcut("r")
            Divider()
            Button("Symbolleiste anpassen …") { ToolbarModel.shared.customizing = true }
            Divider()
            Button("Seiten tauschen") { state.swapPanes() }
                .keyboardShortcut("u")
            Button("Gleiches Verzeichnis gegenüber") { state.mirrorPane() }
                .keyboardShortcut("=")
            Divider()
            Button("Terminal hier öffnen") { state.openTerminal() }
                .keyboardShortcut("t", modifiers: [.command, .option])
        }

        CommandMenu("Gehe zu") {
            Button("Zurück") { state.activePane.goBack() }.keyboardShortcut("[")
            Button("Vorwärts") { state.activePane.goForward() }.keyboardShortcut("]")
            Button("Übergeordneter Ordner") { state.activePane.goUp() }.keyboardShortcut(.upArrow)
            Divider()
            ForEach(Places.favorites, id: \.url) { place in
                Button(place.name) { state.activePane.navigate(to: place.url) }
            }
            Divider()
            Button("Gehe zu Ordner…") { state.sheet = .gotoFolder }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
    }
}

struct Place {
    let name: String
    let symbol: String
    let color: Color
    let url: URL
    var isNetwork = false
    var isEjectable = false
    var isCloud = false
    var inQuickBar = true
    var isRoot = false
}

enum Places {
    static var favorites: [Place] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        return [
            Place(name: "Benutzer", symbol: "house.fill", color: .blue, url: home),
            Place(name: "Schreibtisch", symbol: "menubar.dock.rectangle", color: .purple, url: home.appendingPathComponent("Desktop")),
            Place(name: "Dokumente", symbol: "doc.fill", color: .orange, url: home.appendingPathComponent("Documents")),
            Place(name: "Downloads", symbol: "arrow.down.circle.fill", color: .green, url: home.appendingPathComponent("Downloads")),
            Place(name: "Programme", symbol: "square.grid.3x3.fill", color: .pink, url: URL(fileURLWithPath: "/Applications")),
            Place(name: "iCloud Drive", symbol: "icloud.fill", color: .cyan,
                  url: home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"), isCloud: true),
            Place(name: "Bilder", symbol: "photo.fill", color: .mint, url: home.appendingPathComponent("Pictures"), inQuickBar: false),
        ].filter { fm.fileExists(atPath: $0.url.path) }
    }

    static var volumes: [Place] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey,
                                      .volumeIsEjectableKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.map { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            let network = v?.volumeIsLocal == false
            let external = !network && (v?.volumeIsRemovable == true || v?.volumeIsInternal == false || v?.volumeIsEjectable == true)
            let symbol = network ? "server.rack" : (external ? "externaldrive.fill" : "internaldrive.fill")
            let color: Color = network ? .blue : (external ? .orange : Color(red: 0.95, green: 0.6, blue: 0.1))
            return Place(name: v?.volumeName ?? url.lastPathComponent, symbol: symbol, color: color, url: url,
                         isNetwork: network, isEjectable: network || external,
                         isRoot: v?.volumeIsRootFileSystem == true)
        }
        .sorted { a, b in
            if a.isRoot != b.isRoot { return a.isRoot }          // Startvolume (Macintosh HD) zuerst
            if a.isEjectable != b.isEjectable { return !a.isEjectable } // interne vor externen
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
