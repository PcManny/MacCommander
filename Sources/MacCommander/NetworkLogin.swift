import AppKit
import NetFS

/// Netzlaufwerk eines anderen Macs, auf dem man nur Gast ist (z. B. „Öffentlicher Ordner“):
/// mit Benutzername und Passwort anmelden und den Benutzerordner einbinden.
enum NetworkLogin {

    static func isNetworkVolume(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if let local = (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal { return !local }
        return url.path.hasPrefix("/Volumes/")
    }

    /// Adresse des Servers, auf dem das Laufwerk liegt (z. B. 192.168.10.10)
    static func host(of url: URL) -> String? {
        if let r = (try? url.resourceValues(forKeys: [.volumeURLForRemountingKey]))?.volumeURLForRemounting,
           let h = r.host, !h.isEmpty { return h }
        var s = statfs()
        guard statfs(url.path, &s) == 0 else { return nil }
        let from = withUnsafePointer(to: &s.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        // //benutzer@host/Freigabe
        var rest = from.hasPrefix("//") ? String(from.dropFirst(2)) : from
        if let at = rest.lastIndex(of: "@") { rest = String(rest[rest.index(after: at)...]) }
        return rest.split(separator: "/").first.map(String.init)
    }

    /// Fragt Benutzername und Passwort ab. nil = abgebrochen.
    @MainActor
    static func askCredentials(host: String) -> (user: String, password: String)? {
        let a = NSAlert()
        a.messageText = "Als Benutzer anmelden"
        a.informativeText = "Melde dich mit Namen und Passwort eines Benutzers auf „\(host)“ an. Dann siehst du dessen ganzen Benutzerordner."
        let user = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        user.placeholderString = "Benutzername (z. B. marc)"
        let pw = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        pw.placeholderString = "Passwort"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.addSubview(user); box.addSubview(pw)
        a.accessoryView = box
        a.addButton(withTitle: "Anmelden")
        a.addButton(withTitle: "Abbrechen")
        a.window.initialFirstResponder = user
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let u = user.stringValue.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty else { return nil }
        return (u, pw.stringValue)
    }

    /// Bindet smb://host/Freigabe mit Benutzer und Passwort ein. Probiert zuerst den Benutzerordner.
    static func mount(host: String, user: String, password: String) async throws -> URL {
        try await Task.detached { () throws -> URL in
            var lastError: Int32 = 0
            for share in [user, "Macintosh HD"] {
                var c = URLComponents()
                c.scheme = "smb"; c.host = host; c.path = "/" + share
                guard let url = c.url else { continue }
                var points: Unmanaged<CFArray>?
                let r = NetFSMountURLSync(url as CFURL, nil, user as CFString, password as CFString, nil, nil, &points)
                if r == 0, let arr = points?.takeRetainedValue() as? [String], let first = arr.first {
                    return URL(fileURLWithPath: first)
                }
                if r == EEXIST, let existing = mounted(host: host, share: share) { return existing }
                lastError = r
                if r == EAUTH || r == Int32(EACCES) || r == -6003 { break }   // falsches Passwort: nicht weiter probieren
            }
            let text: String
            switch lastError {
            case EAUTH, Int32(EACCES), -6003: text = "Benutzername oder Passwort falsch."
            case Int32(ENOENT): text = "Auf dem anderen Mac ist für diesen Benutzer keine Freigabe eingeschaltet (Systemeinstellungen → Allgemein → Teilen → Dateifreigabe)."
            default: text = "Anmeldung fehlgeschlagen (\(lastError)): \(String(cString: strerror(lastError)))"
            }
            throw RemoteError(message: text)
        }.value
    }

    /// Schon eingebundene Freigabe finden
    private static func mounted(host: String, share: String) -> URL? {
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeURLForRemountingKey], options: []) ?? []
        return vols.first { v in
            guard let r = (try? v.resourceValues(forKeys: [.volumeURLForRemountingKey]))?.volumeURLForRemounting else { return false }
            return r.host == host && r.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).caseInsensitiveCompare(share) == .orderedSame
        }
    }
}
