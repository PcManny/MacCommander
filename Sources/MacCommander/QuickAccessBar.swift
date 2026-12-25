import AppKit
import SwiftUI

/// Beobachtet das Ein- und Aushängen von Laufwerken.
@MainActor
final class VolumeWatcher: ObservableObject {
    @Published private(set) var volumes: [Place] = Places.volumes
    private var tokens: [NSObjectProtocol] = []

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.volumes = Places.volumes }
            })
        }
    }
}

struct QuickAccessBar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var pane: PaneModel
    let side: Side
    @StateObject private var watcher = VolumeWatcher()

    /// Navigiert in DIESER Seite und macht sie aktiv.
    private func go(_ url: URL) {
        state.activate(side)
        pane.navigate(to: url)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 1) {
                // 1. Laufwerke (Startvolume zuerst, z. B. Macintosh HD, dann Daten …)
                ForEach(watcher.volumes.filter { !$0.isNetwork }, id: \.url) { place in
                    QuickButton(place: place, isCurrent: isCurrent(place.url)) {
                        go(place.url)
                    }
                    .contextMenu {
                        if place.isEjectable {
                            Button("Auswerfen") { eject(place.url) }
                        }
                    }
                }
                // 2. Netzwerk
                networkMenu
                Divider().frame(height: 16).padding(.horizontal, 1)
                // 3. Ordner: Benutzer, Schreibtisch, Dokumente, Downloads, Programme
                ForEach(Places.favorites.filter { !$0.isCloud && $0.inQuickBar }, id: \.url) { place in
                    QuickButton(place: place, isCurrent: isCurrent(place.url)) {
                        go(place.url)
                    }
                }
                Divider().frame(height: 16).padding(.horizontal, 1)
                // 4. iCloud Drive
                ForEach(Places.favorites.filter(\.isCloud), id: \.url) { place in
                    QuickButton(place: place, isCurrent: isCurrent(place.url)) {
                        go(place.url)
                    }
                }
                Divider().frame(height: 16).padding(.horizontal, 1)
                // 5. Papierkorb
                QuickButton(place: Place(name: "Papierkorb", symbol: "trash.fill", color: .gray, url: Self.trashURL),
                            isCurrent: isCurrent(Self.trashURL)) {
                    openTrash()
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
        }
        .background(Color.gray.opacity(0.07))
    }

    private var networkMenu: some View {
        let network = watcher.volumes.filter(\.isNetwork)
        return Menu {
            if network.isEmpty {
                Text("Keine Netzlaufwerke verbunden")
            } else {
                Section("Verbundene Netzlaufwerke") {
                    ForEach(network, id: \.url) { p in
                        Button { go(p.url) } label: { Label(p.name, systemImage: "server.rack") }
                    }
                }
            }
            Divider()
            Button("Mit Server verbinden…") { state.activate(side); state.sheet = .connectServer }
            Button("Netzwerk im Finder öffnen") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Network"))
            }
            Button("Alle Laufwerke (/Volumes)") { go(URL(fileURLWithPath: "/Volumes")) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe.europe.africa.fill")
                    .symbolRenderingMode(.multicolor)
                    .foregroundStyle(.blue)
                Text("Netzwerk").font(.system(size: 11))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
    }

    static var trashURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    }

    /// Der Papierkorb ist von macOS geschützt: ohne „Festplattenvollzugriff“ darf ihn keine App lesen.
    private func openTrash() {
        if FullDiskAccess.hasAccess {
            go(Self.trashURL)
        } else {
            FullDiskAccess.shared.ask()
        }
    }

    private func isCurrent(_ url: URL) -> Bool {
        pane.currentURL.standardizedFileURL.path == url.standardizedFileURL.path
    }

    private func eject(_ url: URL) {
        do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }
        catch { state.showError(error) }
    }
}

struct QuickButton: View {
    let place: Place
    let isCurrent: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: place.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(place.color)
                    .font(.system(size: 11))
                Text(place.name)
                    .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isCurrent ? place.color.opacity(0.22) : (hover ? place.color.opacity(0.12) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(place.url.path)
        .onHover { hover = $0 }
    }
}
