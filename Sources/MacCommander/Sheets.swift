import SwiftUI

struct SheetView: View {
    @EnvironmentObject var state: AppState
    let kind: SheetKind

    @State private var text = ""
    @State private var permanent = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        if case .info(let item) = kind {
            InfoView(item: item)
        } else {
            form
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon.0)
                    .font(.system(size: 26))
                    .foregroundStyle(icon.1)
                Text(title).font(.headline)
            }
            content
            HStack {
                Spacer()
                Button("Abbrechen") { state.sheet = nil }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .tint(icon.1)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear(perform: setup)
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .transfer(_, let sources, _):
            Text(sources.count == 1 ? "„\(sources[0].lastPathComponent)“ nach:" : "\(sources.count) Objekte nach:")
                .foregroundStyle(.secondary)
            if sources.contains(where: { !$0.isFileURL }) || !(transferDest?.isFileURL ?? true) {
                Label("Übertragung mit dem Server", systemImage: "network").font(.caption).foregroundStyle(.blue)
            }
            TextField("Ziel", text: $text).textFieldStyle(.roundedBorder).focused($fieldFocused)
        case .newFolder:
            TextField("Ordnername", text: $text).textFieldStyle(.roundedBorder).focused($fieldFocused)
        case .rename:
            TextField("Neuer Name", text: $text).textFieldStyle(.roundedBorder).focused($fieldFocused)
        case .gotoFolder:
            TextField("Pfad, z. B. ~/Downloads", text: $text).textFieldStyle(.roundedBorder).focused($fieldFocused)
        case .connectServer:
            Text("Serveradresse, z. B. smb://nas.local oder afp://192.168.1.10").foregroundStyle(.secondary).font(.callout)
            TextField("smb://", text: $text).textFieldStyle(.roundedBorder).focused($fieldFocused)
        case .info:
            EmptyView()
        case .delete(let urls):
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(urls, id: \.self) { u in
                        Label(u.lastPathComponent, systemImage: "doc").font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
            if urls.contains(where: { !$0.isFileURL }) {
                Label("Wird auf dem Server endgültig gelöscht.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                Toggle("Endgültig löschen (nicht in den Papierkorb)", isOn: $permanent)
            }
        }
    }

    private var title: String {
        switch kind {
        case .transfer(let move, _, _): return move ? "Verschieben" : "Kopieren"
        case .newFolder: return "Neuer Ordner"
        case .rename(let u): return "„\(u.lastPathComponent)“ umbenennen"
        case .delete(let u): return u.count == 1 ? "1 Objekt löschen?" : "\(u.count) Objekte löschen?"
        case .gotoFolder: return "Gehe zu Ordner"
        case .info: return "Informationen"
        case .connectServer: return "Mit Server verbinden"
        }
    }

    private var confirmTitle: String {
        switch kind {
        case .transfer(let move, _, _): return move ? "Verschieben" : "Kopieren"
        case .newFolder: return "Erstellen"
        case .rename: return "Umbenennen"
        case .delete: return permanent ? "Endgültig löschen" : "In den Papierkorb"
        case .gotoFolder: return "Öffnen"
        case .info: return "OK"
        case .connectServer: return "Verbinden"
        }
    }

    private var icon: (String, Color) {
        switch kind {
        case .transfer(let move, _, _): return move ? ("arrow.right.doc.on.clipboard", .orange) : ("doc.on.doc.fill", .green)
        case .newFolder: return ("folder.fill.badge.plus", .yellow)
        case .rename: return ("pencil.circle.fill", .purple)
        case .delete: return ("trash.circle.fill", .red)
        case .gotoFolder: return ("arrow.forward.circle.fill", .blue)
        case .info: return ("info.circle.fill", .blue)
        case .connectServer: return ("network", .blue)
        }
    }

    private func setup() {
        switch kind {
        case .transfer(_, _, let dest): text = Self.display(dest)
        case .newFolder: text = "Neuer Ordner"
        case .rename(let u): text = u.lastPathComponent
        case .gotoFolder: text = state.activePane.currentURL.path
        case .connectServer: text = UserDefaults.standard.string(forKey: "lastServer") ?? "smb://"
        case .delete, .info: break
        }
        fieldFocused = true
    }

    private var transferDest: URL? {
        if case .transfer(_, _, let d) = kind { return d }
        return nil
    }

    static func display(_ url: URL) -> String {
        url.isFileURL ? url.path : url.absoluteString.removingPercentEncoding ?? url.absoluteString
    }

    private func confirm() {
        let k = kind
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        state.sheet = nil
        switch k {
        case .transfer(let move, let sources, let dest):
            if text == Self.display(dest) || value == Self.display(dest).trimmingCharacters(in: .whitespacesAndNewlines) {
                state.transfer(sources, to: dest, move: move); return
            }
            // Ordnernamen dürfen mit Leerzeichen enden – erst den Text unverändert probieren
            let raw = (text.trimmingCharacters(in: .newlines) as NSString).expandingTildeInPath
            let trimmed = (value as NSString).expandingTildeInPath
            func isFolder(_ p: String) -> Bool {
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
            }
            guard let path = [raw, trimmed].first(where: isFolder) else {
                state.showMessage("Zielordner existiert nicht:\n\(trimmed)"); return
            }
            state.transfer(sources, to: URL(fileURLWithPath: path), move: move)
        case .newFolder:
            guard !value.isEmpty else { return }
            state.makeFolder(named: value)
        case .rename(let u):
            state.rename(u, to: value)
        case .delete(let urls):
            state.delete(urls, permanently: permanent)
        case .gotoFolder:
            let raw = text.trimmingCharacters(in: .newlines)
            let rawExists = FileManager.default.fileExists(atPath: (raw as NSString).expandingTildeInPath)
            state.gotoFolder(rawExists ? raw : value)
        case .connectServer:
            UserDefaults.standard.set(value, forKey: "lastServer")
            state.connectServer(value)
        case .info:
            break
        }
    }
}
