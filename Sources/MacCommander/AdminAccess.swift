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

        return await Task.detached { () -> Result<Void, Error> in
            let script = TempFiles.newFolder().appendingPathComponent("zugriff.sh")
            do { try shellScript.write(to: script, atomically: true, encoding: .utf8) }
            catch { return .failure(error) }
            defer { try? FileManager.default.removeItem(at: script) }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            let log = script.deletingLastPathComponent().appendingPathComponent("zugriff.log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            let exe = Bundle.main.executablePath ?? "/Applications/MacCommander.app/Contents/MacOS/MacCommander"
            p.arguments = ["-e", appleScript, exe, prompt, script.path, log.path, NSUserName()] + targets
            let err = Pipe()
            p.standardError = err
            p.standardOutput = Pipe()
            do { try p.run() } catch { return .failure(error) }
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                lastLog = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                return .success(())
            }
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if msg.contains("-128") { return .failure(CancelledError()) }
            return .failure(RemoteError(message: msg.isEmpty ? "Zugriff konnte nicht erlaubt werden." : msg))
        }.value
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
