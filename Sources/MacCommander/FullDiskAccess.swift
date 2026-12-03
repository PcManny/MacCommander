import AppKit
import SwiftUI

/// Festplattenvollzugriff kann nicht per Systemdialog angefragt werden (Apple erlaubt das nicht).
/// Deshalb macht MacCommander es wie der Mac Cleaner: Ein Leseversuch auf geschützte Dateien sorgt
/// dafür, dass macOS die App (ausgeschaltet) in die Liste „Festplattenvollzugriff“ einträgt.
/// Danach öffnet sich die passende Seite und die App wartet, bis der Regler umgelegt ist.
@MainActor
final class FullDiskAccess: ObservableObject {
    static let shared = FullDiskAccess()
    @Published var granted = FullDiskAccess.hasAccess
    @Published var showSetup = false
    private var timer: Timer?

    nonisolated static var trashPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
    }

    nonisolated static var hasAccess: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: trashPath)) != nil
    }

    /// Leseversuche auf geschützte Orte – das trägt MacCommander in die Liste ein.
    nonisolated static func register() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            home + "/Library/Application Support/com.apple.TCC/TCC.db",
            home + "/Library/Safari/Bookmarks.plist",
            home + "/Library/Mail",
            trashPath,
        ]
        for p in paths {
            _ = FileManager.default.contents(atPath: p)
            _ = try? FileManager.default.contentsOfDirectory(atPath: p)
        }
    }

    /// Beim Start: Fenster zeigen, wenn die Erlaubnis fehlt (nur für die installierte App).
    func checkAtLaunch() {
        granted = Self.hasAccess
        guard !granted, Bundle.main.bundlePath.hasPrefix("/Applications/"),
              !UserDefaults.standard.bool(forKey: "fdaDontAsk") else { return }
        Self.register()
        ask()
    }

    func ask() {
        granted = Self.hasAccess
        showSetup = true
        startWatching()
    }

    func openSettings() {
        Self.register()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        startWatching()
    }

    func startWatching() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in
                let s = FullDiskAccess.shared
                s.granted = FullDiskAccess.hasAccess
                if s.granted || !s.showSetup { s.stopWatching() }
            }
        }
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        let path = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        p.arguments = ["-c", "sleep 1; /usr/bin/open '\(path)'"]
        try? p.run()
        NSApp.terminate(nil)
    }
}

struct AccessSetupView: View {
    @ObservedObject var m = FullDiskAccess.shared
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 72, height: 72)

            if m.granted {
                Label("Geschafft – Festplattenvollzugriff ist erlaubt!", systemImage: "checkmark.circle.fill")
                    .font(.title2.bold()).foregroundStyle(.green)
                Text("MacCommander kann jetzt den Papierkorb und alle geschützten Ordner anzeigen.")
                    .foregroundStyle(.secondary)
                Button("Weiter") {
                    m.showSetup = false
                    state.refreshBoth()
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
            } else {
                Text("Noch ein Schritt: Festplattenvollzugriff erlauben")
                    .font(.title2.bold())
                Text("Damit MacCommander den Papierkorb und geschützte Ordner anzeigen kann, braucht es diese Erlaubnis. MacCommander steht schon in der Liste – du musst nur den Schalter einschalten.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    step(1, "Auf „Einstellungen öffnen“ klicken.")
                    step(2, "Den Schalter bei **MacCommander** einschalten und mit Passwort oder Touch ID bestätigen.")
                    step(3, "Fragt der Mac „Beenden & erneut öffnen“, einfach zustimmen.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

                Button { m.openSettings() } label: {
                    Label("Einstellungen öffnen", systemImage: "gearshape").frame(minWidth: 200)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)

                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 32, height: 32)
                        .onDrag { NSItemProvider(contentsOf: Bundle.main.bundleURL) ?? NSItemProvider() }
                        .help("In die Liste „Festplattenvollzugriff“ ziehen")
                    Text("Steht MacCommander nicht in der Liste? Dann dieses Symbol einfach in die Liste ziehen.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                HStack {
                    ProgressView().controlSize(.small)
                    Text("Warte auf die Erlaubnis …").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Neu starten") { FullDiskAccess.relaunch() }
                        .help("Falls der Schalter schon an ist, aber hier noch nichts passiert")
                    Button("Später") { m.showSetup = false }
                        .keyboardShortcut(.cancelAction)
                }
                Toggle("Beim Start nicht mehr fragen", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: "fdaDontAsk") },
                    set: { UserDefaults.standard.set($0, forKey: "fdaDontAsk") }))
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(28)
        .frame(width: 520)
        .onAppear { if !m.granted { m.startWatching() } }
        .onDisappear { m.stopWatching() }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.callout.bold()).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(Circle().fill(Color.blue))
            Text(text)
        }
    }
}
