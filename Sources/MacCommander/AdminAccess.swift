import Foundation

/// Lesezugriff auf Ordner anderer Benutzer (z. B. alter Benutzer auf demselben Mac).
/// Nach Eingabe eines Administrator-Passworts bekommt der aktuelle Benutzer per Zugriffsliste (ACL)
/// Leserechte. Danach funktioniert Öffnen und Kopieren ganz normal, ohne weitere Abfragen.
enum AdminAccess {

    /// Liegt der Pfad im Benutzerordner eines anderen Benutzers? Dann dessen Benutzerordner.
    static func foreignHome(of path: String) -> String? {
        let parts = (path as NSString).standardizingPath.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "Users" else { return nil }
        let name = parts[1]
        guard name != NSUserName(), name != "Shared" else { return nil }
        return "/Users/" + name
    }

    /// Lohnt es, einen Zugriff per Administrator-Passwort anzubieten?
    static func canOffer(for url: URL) -> Bool {
        guard url.isFileURL, !url.path.hasPrefix(NSHomeDirectory() + "/"), url.path != NSHomeDirectory() else { return false }
        // Netzlaufwerke (z. B. öffentlicher Ordner eines anderen Macs): Passwort hier hilft nicht
        let local = (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal
        return local ?? !url.path.hasPrefix("/Volumes/")
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain,
           [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(e.code) { return true }
        if e.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(e.code) { return true }
        if let u = e.userInfo[NSUnderlyingErrorKey] as? Error { return isPermissionError(u) }
        return false
    }

    private static let shellScript = #"""
    log="$1"; u="$2"; shift 2
    exec >"$log" 2>&1
    dirs="$u allow list,search,readattr,readextattr,readsecurity,file_inherit,directory_inherit"
    files="$u allow read,readattr,readextattr,readsecurity"
    fail=0
    one() {
      if [ -d "$1" ]; then chmod +a "$dirs" "$1" || fail=1
      else chmod +a "$files" "$1" || fail=1; fi
    }
    grant() {
      one "$1"
      [ -d "$1" ] || return
      # Foto-/Musik-/iMovie-Mediatheken schützt macOS extra – überspringen
      find "$1" -mindepth 1 \( -iname '*library' -o -ipath '*/Music/Music' \) -prune -o -type d -exec chmod +a "$dirs" {} +
      find "$1" -mindepth 1 \( -iname '*library' -o -ipath '*/Music/Music' \) -prune -o -type f -exec chmod +a "$files" {} +
    }
    for p in "$@"; do
      echo "== $p"
      if [ "$(dirname "$p")" = "/Users" ]; then
        chmod +a "$u allow list,search,readattr,readextattr,readsecurity" "$p" || fail=1
        for c in "$p"/*; do
          [ -e "$c" ] || continue
          [ "$(basename "$c")" = "Library" ] && continue
          grant "$c"
        done
      else
        grant "$p"
      fi
    done
    echo "fertig fail=$fail"
    exit 0
    """#

    private static let appleScript = """
    on run argv
      set cmd to quoted form of (item 1 of argv) & " --zugriff"
      repeat with i from 3 to count of argv
        set cmd to cmd & " " & quoted form of (item i of argv)
      end repeat
      do shell script cmd with prompt (item 2 of argv) with administrator privileges
    end run
    """

    /// Fragt nach dem Administrator-Passwort und erlaubt das Lesen. true = hat geklappt.
    static func grantRead(_ urls: [URL]) async -> Result<Void, Error> {
        var targets: [String] = []
        for u in urls where u.isFileURL {
            let t = foreignHome(of: u.path) ?? u.path
            if !targets.contains(t) { targets.append(t) }
        }
        guard !targets.isEmpty else { return .success(()) }
        let who = targets.map { foreignHome(of: $0).map { "Benutzer „\(($0 as NSString).lastPathComponent)“" } ?? ($0 as NSString).lastPathComponent }
        let prompt = "MacCommander möchte die Dateien von \(who.joined(separator: ", ")) lesen dürfen. Bitte ein Administrator-Passwort eingeben."

        return await runPrivileged(shellScript, prompt: prompt, args: [NSUserName()] + targets).map { lastLog = $0 }
    }

    /// Führt ein Shell-Skript als Root aus – über MacCommander selbst (mit dessen Festplattenvollzugriff).
    /// Das Skript bekommt: Log-Datei, dann args. Ergebnis: Inhalt der Log-Datei.
    static func runPrivileged(_ scriptText: String, prompt: String, args: [String]) async -> Result<String, Error> {
        await Task.detached { () -> Result<String, Error> in
            let script = TempFiles.newFolder().appendingPathComponent("admin.sh")
            do { try scriptText.write(to: script, atomically: true, encoding: .utf8) }
            catch { return .failure(error) }
            defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            let log = script.deletingLastPathComponent().appendingPathComponent("admin.log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            let exe = Bundle.main.executablePath ?? "/Applications/MacCommander.app/Contents/MacOS/MacCommander"
            p.arguments = ["-e", appleScript, exe, prompt, script.path, log.path] + args
            let err = Pipe()
            p.standardError = err
            p.standardOutput = Pipe()
            do { try p.run() } catch { return .failure(error) }
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                return .success((try? String(contentsOf: log, encoding: .utf8)) ?? "")
            }
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if msg.contains("-128") { return .failure(CancelledError()) }
            return .failure(RemoteError(message: msg.isEmpty ? "Vorgang mit Administratorrechten fehlgeschlagen." : msg))
        }.value
    }

    // MARK: - Löschen / Verschieben mit Administratorrechten

    private static let modifyScript = #"""
    log="$1"; u="$2"; mode="$3"; trash="$4"; shift 4
    exec >"$log" 2>&1
    uniq() { d="$1"; n=2; while [ -e "$d" ]; do d="$1 $n"; n=$((n+1)); done; printf '%s' "$d"; }
    case "$mode" in
      trash)
        for p in "$@"; do
          dst=$(uniq "$trash/$(basename "$p")")
          mv "$p" "$dst" && chown -R "$u" "$dst"
        done ;;
      delete)
        for p in "$@"; do rm -rf "$p"; done ;;
      move)
        while [ $# -ge 2 ]; do
          src="$1"; dst="$2"; shift 2
          [ -e "$dst" ] && rm -rf "$dst"
          mv "$src" "$dst" && chown -R "$u" "$dst"
        done ;;
    esac
    exit 0
    """#

    enum Modify { case trash, delete, move }

    /// Löschen (Papierkorb/endgültig) oder Verschieben mit Administrator-Passwort.
    /// Bei .move enthält paths abwechselnd Quelle und Ziel.
    static func modify(_ mode: Modify, paths: [String]) async -> Result<String, Error> {
        let what: String
        switch mode {
        case .trash: what = "in deinen Papierkorb legen"
        case .delete: what = "endgültig löschen"
        case .move: what = "verschieben"
        }
        let n = mode == .move ? paths.count / 2 : paths.count
        let prompt = "MacCommander möchte \(n == 1 ? "ein Objekt" : "\(n) Objekte") eines anderen Benutzers \(what). Bitte ein Administrator-Passwort eingeben."
        let modeArg: String = mode == .trash ? "trash" : mode == .delete ? "delete" : "move"
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
        return await runPrivileged(modifyScript, prompt: prompt, args: [NSUserName(), modeArg, trash] + paths)
    }

    struct CancelledError: Error {}

    /// Ausgabe des letzten Freigabe-Laufs (für Fehlermeldungen)
    nonisolated(unsafe) static var lastLog = ""

    /// Kann der Ordner jetzt gelesen werden?
    static func readable(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
        if isDir.boolValue { return (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    /// Meldung, wenn es nach dem Passwort trotzdem nicht geht
    static func stillBlockedMessage(_ url: URL) -> String {
        var t = "Das Passwort wurde angenommen, aber „\(url.lastPathComponent)“ ist immer noch gesperrt.\n\n"
        if !FullDiskAccess.hasAccess {
            t += "macOS schützt Dokumente und Schreibtisch zusätzlich. Bitte für MacCommander den Festplattenvollzugriff einschalten (Knopf „Festplattenvollzugriff…“), MacCommander neu starten und dann nochmal „Zugriff erlauben“ wählen."
        } else {
            let tail = lastLog.split(separator: "\n").suffix(8).joined(separator: "\n")
            t += "Details:\n" + tail
        }
        return t
    }
}
