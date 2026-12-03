import AppKit
import SwiftUI

/// Fenster „Verbindungen“: gespeicherte Server links, Formular rechts 
struct ConnectionsView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var store = ConnectionStore.shared
    @State private var selection: UUID?
    @State private var password = ""
    @State private var status: String?
    @State private var connecting = false

    private var index: Int? { store.connections.firstIndex { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                Group {
                    if let i = index {
                        ConnectionForm(conn: $store.connections[i], password: $password,
                                       status: status, connecting: connecting) { connect(store.connections[i]) }
                    } else {
                        typeChooser
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.gray.opacity(0.06))
            }
            Divider()
            HStack {
                Text("Passwörter werden sicher im Schlüsselbund gespeichert.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Schließen") {
                    savePassword()
                    state.showConnections = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(10)
        }
        .frame(width: 760, height: 600)
        .onChange(of: selection) { old, new in
            if let old, let c = store.connections.first(where: { $0.id == old }) { c.password = password }
            password = store.connections.first { $0.id == new }?.password ?? ""
            status = nil
        }
    }

    // MARK: Liste links

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(store.connections) { c in
                    HStack(spacing: 8) {
                        Image(systemName: c.type.symbol)
                            .font(.system(size: 18))
                            .foregroundStyle(color(c.type))
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.displayName).lineLimit(1)
                            Text(c.type.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(c.id)
                    .contextMenu {
                        Button("Verbinden") { selection = c.id; connect(c) }
                        Button("Löschen", role: .destructive) { remove(c.id) }
                    }
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 2) {
                Button { selection = nil } label: { Image(systemName: "plus").frame(width: 22, height: 20) }
                    .help("Neue Verbindung")
                Button { if let s = selection { remove(s) } } label: { Image(systemName: "minus").frame(width: 22, height: 20) }
                    .disabled(selection == nil)
                    .help("Verbindung löschen")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
        .frame(width: 220)
    }

    // MARK: Auswahl des Typs (wenn nichts gewählt ist)

    private var typeChooser: some View {
        VStack(spacing: 18) {
            Text("Neue Verbindung").font(.title2.bold())
            Text("Womit möchtest du dich verbinden?").foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                typeButton(.ftp, "FTP & FTPS", "Klassischer Dateiserver, Webspace")
                typeButton(.sftp, "SFTP", "Sicher über SSH (Linux, Raspberry Pi, Server)")
                typeButton(.smb, "SMB", "Windows-Freigabe, NAS, anderer Mac")
                typeButton(.webdav, "WebDAV", "Nextcloud, ownCloud, Webspeicher")
                presetButton("3D-Drucker (Bambu Lab)", "FTPS Port 990, Benutzer bblp, Zugangscode", symbol: "printer.fill", color: .pink) {
                    var c = RemoteConnection()
                    c.name = "Bambu Drucker"
                    c.type = .ftpsImplicit
                    c.port = 990
                    c.user = "bblp"
                    c.allowSelfSigned = true
                    return c
                }
                presetButton("3D-Drucker (Klipper / Pi)", "SFTP Port 22, z. B. Benutzer pi", symbol: "printer.fill", color: .teal) {
                    var c = RemoteConnection()
                    c.name = "Klipper Drucker"
                    c.type = .sftp
                    c.port = 22
                    c.user = "pi"
                    c.remotePath = "printer_data/gcodes"
                    return c
                }
            }
            .padding(.horizontal, 30)
        }
    }

    private func typeButton(_ type: RemoteType, _ title: String, _ sub: String) -> some View {
        Button {
            var c = RemoteConnection()
            c.type = type
            c.port = type.defaultPort
            store.connections.append(c)
            selection = c.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: type.symbol)
                    .font(.system(size: 24))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(RoundedRectangle(cornerRadius: 10).fill(color(type).gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(color(type).opacity(0.35)))
        }
        .buttonStyle(.plain)
    }

    private func presetButton(_ title: String, _ sub: String, symbol: String, color: Color,
                              make: @escaping () -> RemoteConnection) -> some View {
        Button {
            let c = make()
            store.connections.append(c)
            selection = c.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(RoundedRectangle(cornerRadius: 10).fill(color.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(color.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }

    private func color(_ t: RemoteType) -> Color {
        switch t {
        case .ftp, .ftps: return .blue
        case .ftpsImplicit: return .pink
        case .sftp: return .green
        case .smb: return .orange
        case .webdav: return .purple
        }
    }

    // MARK: Aktionen

    private func remove(_ id: UUID) {
        Keychain.delete(account: id.uuidString)
        store.connections.removeAll { $0.id == id }
        if selection == id { selection = nil }
    }

    private func savePassword() {
        if let i = index { store.connections[i].password = password }
    }

    private func connect(_ conn: RemoteConnection) {
        guard !conn.host.trimmingCharacters(in: .whitespaces).isEmpty else { status = "Bitte einen Server eintragen."; return }
        if conn.id == selection { conn.password = password }
        let pw = conn.id == selection ? password : conn.password
        if pw.isEmpty, !conn.anonymous, !conn.savesPassword, conn.type != .sftp {
            selection = conn.id
            status = "Passwort wird nicht gespeichert – bitte eintippen und erneut verbinden."
            return
        }
        connecting = true
        status = "Verbinde mit \(conn.host) …"
        let pane = state.activePane
        Task {
            do {
                if conn.type.isMounted {
                    let mountPoint = try await NetMount.mount(conn, password: pw)
                    pane.navigate(to: mountPoint)
                } else {
                    let client: RemoteClient
                    switch conn.type {
                    case .sftp: client = try SFTPClient(conn, password: pw)
                    case .ftps, .ftpsImplicit: client = try FTPSClient(conn, password: pw)
                    default: client = FTPClient(conn, password: pw)
                    }
                    var start = conn.remotePath.trimmingCharacters(in: .whitespaces)
                    if start.isEmpty {
                        start = try await client.home()
                    } else if !start.hasPrefix("/") {
                        // relativer Pfad = ab dem Startordner des Benutzers
                        start = RemotePath.join(try await client.home(), start)
                    }
                    _ = try await client.list(start)          // Anmeldung prüfen
                    RemoteRegistry.shared.register(client, for: conn)
                    pane.navigate(to: conn.url(path: start))
                }
                connecting = false
                status = nil
                state.showConnections = false
            } catch {
                connecting = false
                status = error.localizedDescription
            }
        }
    }
}

// MARK: - Formular rechts

private struct ConnectionForm: View {
    @Binding var conn: RemoteConnection
    @Binding var password: String
    let status: String?
    let connecting: Bool
    let onConnect: () -> Void
    @State private var pythonOK = PythonFinder.path != nil

    private var isFTP: Bool { conn.isFTPFamily }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: conn.type.symbol).font(.system(size: 26)).foregroundStyle(.blue)
                Text(conn.type.title).font(.title3.bold())
            }
            .padding(.bottom, 14)

            Form {
                TextField("Name:", text: $conn.name, prompt: Text("z. B. Mein Webspace"))
                Picker("Typ:", selection: $conn.type) {
                    ForEach(RemoteType.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: conn.type) { old, new in
                    if conn.port == old.defaultPort { conn.port = new.defaultPort }
                }
                LabeledContent("Server:") {
                    HStack(spacing: 8) {
                        TextField("", text: $conn.host, prompt: Text("ftp.beispiel.de oder 192.168.1.10"))
                            .labelsHidden()
                        Text("Port:")
                        TextField("", value: $conn.port, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 60)
                    }
                }
                TextField("Login:", text: $conn.user)
                    .disabled(conn.anonymous)
                SecureField("Passwort:", text: $password)
                    .disabled(conn.anonymous)
                Toggle("Passwort speichern (im Schlüsselbund)", isOn: $conn.savesPassword)
                    .disabled(conn.anonymous)
                    .onChange(of: conn.savesPassword) { _, on in
                        if on { conn.password = password } else { Keychain.delete(account: conn.id.uuidString) }
                    }
                if conn.type != .sftp {
                    Toggle("Anonymes Login (Gast)", isOn: $conn.anonymous)
                }
                if isFTP {
                    Picker("Modus:", selection: $conn.passive) {
                        Text("Passiv").tag(true)
                        Text("Aktiv").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
                if conn.type == .ftps || conn.type == .ftpsImplicit {
                    Toggle("Zertifikat nicht prüfen (selbst ausgestellt, z. B. 3D-Drucker)", isOn: $conn.allowSelfSigned)
                }
                TextField(conn.type == .smb ? "Freigabe:" : "Remote Pfad:", text: $conn.remotePath,
                          prompt: Text(conn.type == .smb ? "z. B. Daten" : "leer = Startordner"))
            }
            .formStyle(.columns)

            if (conn.type == .ftps || conn.type == .ftpsImplicit) && !pythonOK {
                PythonHint(pythonOK: $pythonOK).padding(.top, 10)
            }
            if conn.type == .ftpsImplicit {
                Text("Bambu Lab: Login „bblp“, Passwort = Zugangscode vom Drucker-Display (Einstellungen → WLAN / LAN-Modus). Drucker und Mac müssen im selben Netz sein.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if !conn.savesPassword {
                Text("Das Passwort wird nicht gespeichert und bei jedem Verbinden neu abgefragt.")
                    .font(.caption).foregroundStyle(.orange)
                    .padding(.top, 6)
            }
            if conn.type == .sftp {
                Text("SSH-Schlüssel aus ~/.ssh werden automatisch benutzt. Beim ersten Verbinden merkt sich der Mac den Server-Schlüssel.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
            if conn.type.isMounted {
                Text("Wird von macOS als Laufwerk eingebunden und erscheint danach auch in der Schnellleiste.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 10)
            }

            Spacer()

            HStack {
                if let status {
                    if connecting { ProgressView().controlSize(.small) }
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(connecting ? Color.secondary : Color.red)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                Spacer()
                Button {
                    onConnect()
                } label: {
                    Label("Verbinden", systemImage: "bolt.horizontal.fill").frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(connecting)
            }
        }
        .padding(24)
    }
}

/// Hinweis, wenn für FTPS (z. B. Bambu-Lab-Drucker) noch kein Python 3 auf dem Mac ist
private struct PythonHint: View {
    @Binding var pythonOK: Bool
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Für FTPS braucht MacCommander Python 3 – einmalig installieren:", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.bold()).foregroundStyle(.orange)
            Text("Am einfachsten über Apples Befehlszeilenwerkzeuge (kostenlos, etwa 1 GB, dauert ein paar Minuten). Alternativ das Installationsprogramm von python.org.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Python installieren (Apple)") { PythonFinder.installAppleTools() }
                    .buttonStyle(.borderedProminent).tint(.orange)
                Link("python.org", destination: PythonFinder.downloadPage)
                Spacer()
                Button("Erneut prüfen") {
                    pythonOK = PythonFinder.path != nil
                    checked = true
                }
            }
            if checked && !pythonOK {
                Text("Noch nicht gefunden – bitte die Installation abschließen.").font(.caption).foregroundStyle(.red)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
    }
}
