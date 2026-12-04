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
        a.informativeText = "Melde dich mit Namen und Passwort eines Benutzers auf „\(host)“ an. Danach wählst du, welche Freigabe geöffnet wird (z. B. den Benutzerordner)."
        let user = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        user.placeholderString = "Benutzername"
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

    /// Meldet sich bei smb://host an. macOS zeigt danach die Liste der Freigaben zur Auswahl
    /// (Benutzerordner, Macintosh HD, öffentliche Ordner …).
    static func mount(host: String, user: String, password: String) async throws -> URL {
        try await Task.detached { () throws -> URL in
            var c = URLComponents()
            c.scheme = "smb"; c.host = host
            guard let url = c.url else { throw RemoteError(message: "Ungültige Serveradresse.") }
            let openOptions: NSMutableDictionary = ["UIOption": "AllowUI"]
            let mountOptions: NSMutableDictionary = ["MountAtMountDir": false]
            var points: Unmanaged<CFArray>?
            let r = NetFSMountURLSync(url as CFURL, nil, user as CFString, password as CFString,
                                      openOptions as CFMutableDictionary, mountOptions as CFMutableDictionary, &points)
            if r == 0, let arr = points?.takeRetainedValue() as? [String], let first = arr.first {
                return URL(fileURLWithPath: first)
            }
            switch r {
            case Int32(ECANCELED), -128, -6008: throw AdminAccess.CancelledError()
            case EAUTH, Int32(EACCES), -6003: throw RemoteError(message: "Benutzername oder Passwort falsch.")
            case EEXIST: throw RemoteError(message: "Diese Freigabe ist schon eingebunden – in der Schnellleiste unter „Laufwerke“.")
            default: throw RemoteError(message: "Anmeldung fehlgeschlagen (\(r)): \(String(cString: strerror(r)))")
            }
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
