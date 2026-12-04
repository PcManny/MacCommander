import Foundation

/// MacCommander als eigener Hilfsprozess mit Administratorrechten.
/// Der Befehl `osascript … with administrator privileges` läuft sonst als „osascript“, und macOS
/// verweigert ihm Dokumente/Schreibtisch anderer Benutzer. Deshalb startet MacCommander sich selbst
/// (als Root) und macht sich für sich selbst verantwortlich – dann gilt sein Festplattenvollzugriff.
enum PrivilegedHelper {
    static let flag = "--zugriff"
    private static let envKey = "MC_SELF_RESPONSIBLE"

    /// Beim Start aufrufen. Läuft die App als Hilfsprozess, erledigt sie die Arbeit und beendet sich.
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.count >= 3, args[1] == flag else { return }
        if ProcessInfo.processInfo.environment[envKey] == nil {
            exit(respawnSelfResponsible(args))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = Array(args.dropFirst(2))   // Skript, Log, Benutzer, Ordner …
        do { try p.run() } catch { exit(1) }
        p.waitUntilExit()
        exit(p.terminationStatus)
    }

    /// Startet sich selbst neu, diesmal „selbst verantwortlich“ (eigene Datenschutz-Rechte).
    private static func respawnSelfResponsible(_ args: [String]) -> Int32 {
        guard let exe = Bundle.main.executablePath else { return 1 }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") {
            _ = unsafeBitCast(sym, to: Disclaim.self)(&attr, 1)
        }
        var env = ProcessInfo.processInfo.environment
        env[envKey] = "1"
        let cArgs = args.map { strdup($0) } + [nil]
        let cEnv = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (cArgs + cEnv).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, exe, nil, &attr, cArgs, cEnv) == 0 else { return 1 }
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        return (status >> 8) & 0xff
    }
}
