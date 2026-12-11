import AppKit
import Foundation
import NetFS
import Security
import UniformTypeIdentifiers

// MARK: - Verbindungsdaten

enum RemoteType: String, Codable, CaseIterable, Identifiable {
    case ftp, ftps, ftpsImplicit, sftp, smb, webdav
    var id: String { rawValue }

    var title: String {
        switch self {
        case .ftp: return "FTP"
        case .ftps: return "FTPS explizit (FTP mit TLS)"
        case .ftpsImplicit: return "FTPS implizit (z. B. Bambu Lab)"
        case .sftp: return "SFTP (SSH)"
        case .smb: return "SMB (Windows / NAS)"
        case .webdav: return "WebDAV"
        }
    }

    var defaultPort: Int {
        switch self {
        case .ftp, .ftps: return 21
        case .ftpsImplicit: return 990
        case .sftp: return 22
        case .smb: return 445
        case .webdav: return 443
        }
    }

    var symbol: String {
        switch self {
        case .ftp, .ftps: return "server.rack"
        case .ftpsImplicit: return "printer.fill"
        case .sftp: return "lock.shield.fill"
        case .smb: return "externaldrive.connected.to.line.below.fill"
        case .webdav: return "globe"
        }
    }

    /// FTP/FTPS/SFTP zeigt MacCommander selbst an, SMB/WebDAV bindet macOS als Laufwerk ein.
    var isMounted: Bool { self == .smb || self == .webdav }
}

struct RemoteConnection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var type: RemoteType = .ftp
    var host = ""
    var port = 21
    var user = ""
    var anonymous = false
    var passive = true
    var remotePath = ""
    /// nil = ja (ältere gespeicherte Verbindungen)
    var keepPassword: Bool?
    var selfSigned: Bool?

    var savesPassword: Bool {
        get { keepPassword ?? true }
        set { keepPassword = newValue }
    }

    /// Zertifikat nicht prüfen (selbst ausgestellt, z. B. 3D-Drucker)
    var allowSelfSigned: Bool {
        get { selfSigned ?? false }
        set { selfSigned = newValue }
    }

    var isFTPFamily: Bool { type == .ftp || type == .ftps || type == .ftpsImplicit }

    var displayName: String { name.isEmpty ? (host.isEmpty ? "Neue Verbindung" : host) : name }

    var password: String {
        get { savesPassword ? (Keychain.get(account: id.uuidString) ?? "") : "" }
        nonmutating set {
            if savesPassword { Keychain.set(newValue, account: id.uuidString) }
            else { Keychain.delete(account: id.uuidString) }
        }
    }

    /// Basis-URL, unter der die Seite den Server anzeigt, z. B. ftp://host:21/
    func url(path: String = "/") -> URL {
        var c = URLComponents()
        c.scheme = type == .sftp ? "sftp" : (type == .ftp ? "ftp" : "ftps")
        c.host = host
        c.port = port
        c.path = path.hasPrefix("/") ? path : "/" + path
        return c.url ?? URL(string: "ftp://invalid/")!
    }
}

@MainActor
final class ConnectionStore: ObservableObject {
    static let shared = ConnectionStore()
    @Published var connections: [RemoteConnection] = [] { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: "connections"),
           let list = try? JSONDecoder().decode([RemoteConnection].self, from: data) {
            connections = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(connections) {
            UserDefaults.standard.set(data, forKey: "connections")
        }
    }
}

// MARK: - Schlüsselbund (Passwörter nie im Klartext speichern)

enum Keychain {
    private static let service = "app.maccommander.MacCommander.connections"

    static func set(_ password: String, account: String) {
        delete(account: account)
        guard !password.isEmpty else { return }
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(password.utf8),
        ]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func get(account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Pfade auf dem Server

enum RemotePath {
    static func path(of url: URL) -> String {
        let p = url.path
        return p.isEmpty ? "/" : p
    }

    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }

    static func url(_ base: URL, path: String) -> URL {
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        c.path = path.hasPrefix("/") ? path : "/" + path
        c.query = nil
        return c.url ?? base
    }

    static func key(_ url: URL) -> String {
        "\(url.scheme ?? "")://\(url.host ?? ""):\(url.port ?? 0)"
    }

    static func isRoot(_ url: URL) -> Bool {
        let p = url.path
        return p.isEmpty || p == "/"
    }
}

struct RemoteEntry: Sendable {
    var name: String
    var isDir: Bool
    var isLink: Bool
    var size: Int64
    var modified: Date
}

struct RemoteError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Aktive Verbindungen

@MainActor
final class RemoteRegistry {
    static let shared = RemoteRegistry()
    private var clients: [String: RemoteClient] = [:]
    private var names: [String: String] = [:]

    func register(_ client: RemoteClient, for conn: RemoteConnection) {
        let key = RemotePath.key(conn.url())
        clients[key] = client
        names[key] = conn.displayName
    }

    func client(for url: URL) -> RemoteClient? { clients[RemotePath.key(url)] }
    func name(for url: URL) -> String { names[RemotePath.key(url)] ?? (url.host ?? "Server") }

    func disconnect(_ url: URL) {
        let key = RemotePath.key(url)
        clients[key]?.close()
        clients[key] = nil
        names[key] = nil
    }
}

// MARK: - Client-Schnittstelle

protocol RemoteClient: AnyObject, Sendable {
    func list(_ path: String) async throws -> [RemoteEntry]
    func downloadFile(_ path: String, to local: URL) async throws
    func uploadFile(_ local: URL, to path: String) async throws
    func deleteFile(_ path: String) async throws
    func removeDir(_ path: String) async throws
    func makeDir(_ path: String) async throws
    func rename(_ from: String, to: String) async throws
    func downloadItem(_ path: String, isDir: Bool, to local: URL) async throws
    func uploadItem(_ local: URL, to path: String) async throws
    /// Startordner nach dem Anmelden (Home-Verzeichnis des Benutzers)
    func home() async throws -> String
    func close()
}

extension RemoteClient {
    func downloadItem(_ path: String, isDir: Bool, to local: URL) async throws {
        guard isDir else { try await downloadFile(path, to: local); return }
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        for e in try await list(path) {
            try await downloadItem(RemotePath.join(path, e.name), isDir: e.isDir, to: local.appendingPathComponent(e.name))
        }
    }

    func uploadItem(_ local: URL, to path: String) async throws {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: local.path, isDirectory: &isDir)
        guard isDir.boolValue else { try await uploadFile(local, to: path); return }
        try? await makeDir(path)
        for child in try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) {
            try await uploadItem(child, to: RemotePath.join(path, child.lastPathComponent))
        }
    }

    func deleteItem(_ path: String, isDir: Bool) async throws {
        guard isDir else { try await deleteFile(path); return }
        for e in try await list(path) {
            try await deleteItem(RemotePath.join(path, e.name), isDir: e.isDir && !e.isLink)
        }
        try await removeDir(path)
    }

    func close() {}
    func home() async throws -> String { "/" }
}

// MARK: - Prozesse ausführen

enum Proc {
    struct Result { let out: String; let err: String; let status: Int32 }

    static func run(_ exe: String, _ args: [String], env: [String: String] = [:], stdin: String? = nil) async throws -> Result {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                var e = ProcessInfo.processInfo.environment
                for (k, v) in env { e[k] = v }
                p.environment = e
                let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
                p.standardOutput = outPipe
                p.standardError = errPipe
                p.standardInput = inPipe
                do { try p.run() } catch { cont.resume(throwing: error); return }
                if let s = stdin { inPipe.fileHandleForWriting.write(Data(s.utf8)) }
                try? inPipe.fileHandleForWriting.close()
                var errData = Data()
                let g = DispatchGroup()
                g.enter()
                DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); g.leave() }
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                g.wait()
                p.waitUntilExit()
                cont.resume(returning: Result(out: String(decoding: outData, as: UTF8.self),
                                              err: String(decoding: errData, as: UTF8.self),
                                              status: p.terminationStatus))
            }
        }
    }
}

// MARK: - Verzeichnislisten lesen (Unix- und Windows-Format)

enum ListingParser {
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    static func parse(_ text: String) -> [RemoteEntry] {
        text.split(whereSeparator: \.isNewline).compactMap { parseLine(String($0)) }
            .filter { $0.name != "." && $0.name != ".." }
    }

    static func parseLine(_ line: String) -> RemoteEntry? {
        if line.hasPrefix("sftp>") || line.lowercased().hasPrefix("total ") { return nil }
        if let dos = parseDOS(line) { return dos }
        guard let first = line.first, "-dlbcps".contains(first) else { return nil }

        // Wörter mit ihrer Position merken, damit Namen mit Leerzeichen erhalten bleiben
        var tokens: [(String, String.Index)] = []
        var i = line.startIndex
        while i < line.endIndex {
            while i < line.endIndex, line[i].isWhitespace { i = line.index(after: i) }
            guard i < line.endIndex else { break }
            let start = i
            while i < line.endIndex, !line[i].isWhitespace { i = line.index(after: i) }
            tokens.append((String(line[start..<i]), i))
        }
        // Monat suchen: davor Größe, danach Tag und Uhrzeit/Jahr
        guard let m = tokens.indices.first(where: { idx in
            idx >= 2 && idx + 3 < tokens.count + 1 && idx + 2 < tokens.count
                && months.contains(tokens[idx].0.lowercased().prefix(3).description)
                && tokens[idx].0.count == 3
                && Int64(tokens[idx - 1].0) != nil && Int(tokens[idx + 1].0) != nil
        }) else { return nil }

        let size = Int64(tokens[m - 1].0) ?? 0
        let timeTok = tokens[m + 2]
        var nameStart = timeTok.1
        if nameStart < line.endIndex { nameStart = line.index(after: nameStart) }
        var name = String(line[nameStart...])
        let isLink = first == "l"
        if isLink, let r = name.range(of: " -> ") { name = String(name[..<r.lowerBound]) }
        if let slash = name.lastIndex(of: "/"), name.count > 1 { name = String(name[name.index(after: slash)...]) }
        guard !name.isEmpty else { return nil }

        let date = parseDate(month: tokens[m].0, day: tokens[m + 1].0, timeOrYear: timeTok.0)
        return RemoteEntry(name: name, isDir: first == "d" || (isLink && !name.contains(".")), isLink: isLink,
                           size: size, modified: date)
    }

    private static func parseDate(month: String, day: String, timeOrYear: String) -> Date {
        let cal = Calendar(identifier: .gregorian)
        let mIdx = (months.firstIndex(of: month.lowercased().prefix(3).description) ?? 0) + 1
        var c = DateComponents()
        c.month = mIdx
        c.day = Int(day)
        let now = Date()
        if timeOrYear.contains(":") {
            let parts = timeOrYear.split(separator: ":")
            c.hour = Int(parts[0]); c.minute = Int(parts[1])
            c.year = cal.component(.year, from: now)
            if let d = cal.date(from: c), d > now.addingTimeInterval(86400) { c.year! -= 1 }
        } else {
            c.year = Int(timeOrYear)
        }
        return cal.date(from: c) ?? .distantPast
    }

    // z. B. "12-03-26  08:49PM       <DIR>          Ordner"
    private static func parseDOS(_ line: String) -> RemoteEntry? {
        let pattern = #"^(\d{2})-(\d{2})-(\d{2,4})\s+(\d{1,2}):(\d{2})(AM|PM)?\s+(<DIR>|\d+)\s+(.+)$"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        func g(_ i: Int) -> String { Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
        var c = DateComponents()
        c.month = Int(g(1)); c.day = Int(g(2))
        var y = Int(g(3)) ?? 2000
        if y < 100 { y += y < 70 ? 2000 : 1900 }
        c.year = y
        var h = Int(g(4)) ?? 0
        if g(6) == "PM", h < 12 { h += 12 }
        if g(6) == "AM", h == 12 { h = 0 }
        c.hour = h; c.minute = Int(g(5))
        let isDir = g(7) == "<DIR>"
        return RemoteEntry(name: g(8), isDir: isDir, isLink: false, size: isDir ? 0 : Int64(g(7)) ?? 0,
                           modified: Calendar(identifier: .gregorian).date(from: c) ?? .distantPast)
    }
}

// MARK: - FTP / FTPS über das eingebaute curl

final class FTPClient: RemoteClient, @unchecked Sendable {
    private let conn: RemoteConnection
    private let password: String

    init(_ conn: RemoteConnection, password: String) {
        self.conn = conn
        self.password = password
    }

    private var base: String {
        let host = conn.host.contains(":") ? "[\(conn.host)]" : conn.host
        return (conn.type == .ftpsImplicit ? "ftps://" : "ftp://") + "\(host):\(conn.port)"
    }

    /// %2F am Anfang = absoluter Pfad ab der Server-Wurzel
    private func url(_ path: String, dir: Bool) -> String {
        let parts = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#;"))) ?? String($0)
        }
        var s = base + "/%2F" + parts.joined(separator: "/")
        if dir && !s.hasSuffix("/") { s += "/" }
        return s
    }

    private func config() -> String {
        func q(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let user = conn.anonymous || conn.user.isEmpty ? "anonymous" : conn.user
        let pw = conn.anonymous || conn.user.isEmpty ? "anonymous@" : password
        return "user = \"\(q(user)):\(q(pw))\"\n"
    }

    /// Gemeinsame Einstellungen: Modus, Verschlüsselung, Zertifikat
    private var tlsArgs: [String] {
        var a: [String] = []
        if !conn.passive { a += ["--ftp-port", "-"] }
        if conn.type == .ftps { a += ["--ssl-reqd"] }
        if conn.allowSelfSigned { a += ["-k"] }
        return a
    }

    private func curl(_ args: [String]) async throws -> String {
        let a = ["-s", "-S", "--connect-timeout", "20", "-K", "-"] + tlsArgs
        let r = try await Proc.run("/usr/bin/curl", a + args, stdin: config())
        guard r.status == 0 else {
            let msg = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteError(message: msg.isEmpty ? "FTP-Fehler (\(r.status))" : msg.replacingOccurrences(of: "curl: ", with: ""))
        }
        return r.out
    }

    func list(_ path: String) async throws -> [RemoteEntry] {
        ListingParser.parse(try await curl([url(path, dir: true)]))
    }

    func downloadFile(_ path: String, to local: URL) async throws {
        _ = try await curl(["-o", local.path, url(path, dir: false)])
    }

    func uploadFile(_ local: URL, to path: String) async throws {
        _ = try await curl(["--ftp-create-dirs", "-T", local.path, url(path, dir: false)])
    }

    private func command(_ cmds: [String]) async throws {
        var args: [String] = []
        for c in cmds { args += ["-Q", c] }
        _ = try await curl(args + ["--list-only", "-o", "/dev/null", base + "/%2F"])
    }

    func home() async throws -> String {
        let r = try await Proc.run("/usr/bin/curl",
                                   ["-s", "-v", "--connect-timeout", "20", "-K", "-", "--list-only", "-o", "/dev/null"]
                                   + tlsArgs + [base + "/"], stdin: config())
        guard r.status == 0 else {
            let line = r.err.split(whereSeparator: \.isNewline).last { $0.hasPrefix("curl:") }.map(String.init) ?? "FTP-Fehler (\(r.status))"
            throw RemoteError(message: line.replacingOccurrences(of: "curl: ", with: ""))
        }
        // Antwort auf PWD: < 257 "/home/user" is the current directory
        for line in r.err.split(whereSeparator: \.isNewline) where line.hasPrefix("< 257") {
            if let a = line.firstIndex(of: "\""), let b = line[line.index(after: a)...].firstIndex(of: "\"") {
                let p = String(line[line.index(after: a)..<b])
                return p.isEmpty ? "/" : p
            }
        }
        return "/"
    }

    func deleteFile(_ path: String) async throws { try await command(["DELE \(path)"]) }
    func removeDir(_ path: String) async throws { try await command(["RMD \(path)"]) }
    func makeDir(_ path: String) async throws { try await command(["MKD \(path)"]) }
    func rename(_ from: String, to: String) async throws { try await command(["RNFR \(from)", "RNTO \(to)"]) }
}

// MARK: - SFTP über das eingebaute sftp (OpenSSH)

final class SFTPClient: RemoteClient, @unchecked Sendable {
    private let conn: RemoteConnection
    private let password: String
    private let controlDir: URL
    private let askpass: URL

    init(_ conn: RemoteConnection, password: String) throws {
        self.conn = conn
        self.password = password
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacCommander", isDirectory: true)
        // Kurzer Pfad ohne Leerzeichen: ssh zerlegt "-o ControlPath=…" an Leerzeichen
        // ("Application Support"), und Socket-Pfade dürfen nur ~104 Zeichen lang sein.
        controlDir = URL(fileURLWithPath: "/tmp/maccommander-ssh-\(getuid())", isDirectory: true)
        askpass = support.appendingPathComponent("askpass.sh")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: controlDir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: controlDir.path)
        // Kleines Hilfsskript: gibt das Passwort aus der Umgebung an ssh weiter (keine Datei mit Passwort)
        let script = "#!/bin/sh\nprintf '%s\\n' \"$MC_SFTP_PW\"\n"
        try script.write(to: askpass, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: askpass.path)
    }

    private var target: String { conn.user.isEmpty ? conn.host : "\(conn.user)@\(conn.host)" }

    private var sshOptions: [String] {
        ["-o", "BatchMode=no",
         "-o", "StrictHostKeyChecking=accept-new",
         "-o", "ConnectTimeout=20",
         "-o", "NumberOfPasswordPrompts=1",
         "-o", "ControlMaster=auto",
         "-o", "ControlPath=\(controlDir.path)/cm-%C",
         "-o", "ControlPersist=300"]
    }

    private func q(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @discardableResult
    private func batch(_ commands: String) async throws -> String {
        let env = ["SSH_ASKPASS": askpass.path, "SSH_ASKPASS_REQUIRE": "force", "DISPLAY": ":0", "MC_SFTP_PW": password]
        let args = sshOptions + ["-q", "-P", String(conn.port), "-b", "-", target]
        let r = try await Proc.run("/usr/bin/sftp", args, env: env, stdin: commands + "\n")
        guard r.status == 0 else {
            let msg = r.err.split(whereSeparator: \.isNewline).map(String.init)
                .filter { !$0.hasPrefix("Warning: Permanently added") }.joined(separator: "\n")
            throw RemoteError(message: msg.isEmpty ? "SFTP-Fehler (\(r.status))" : msg)
        }
        return r.out
    }

    func list(_ path: String) async throws -> [RemoteEntry] {
        ListingParser.parse(try await batch("cd \(q(path))\nls -la"))
    }

    func downloadFile(_ path: String, to local: URL) async throws { try await batch("get \(q(path)) \(q(local.path))") }
    func uploadFile(_ local: URL, to path: String) async throws { try await batch("put \(q(local.path)) \(q(path))") }

    func downloadItem(_ path: String, isDir: Bool, to local: URL) async throws {
        try await batch("get \(isDir ? "-r " : "")\(q(path)) \(q(local.path))")
    }

    func uploadItem(_ local: URL, to path: String) async throws {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: local.path, isDirectory: &isDir)
        if isDir.boolValue { try? await makeDir(path) }
        try await batch("put \(isDir.boolValue ? "-r " : "")\(q(local.path)) \(q(path))")
    }

    func home() async throws -> String {
        let out = try await batch("pwd")
        for line in out.split(whereSeparator: \.isNewline) where line.contains("Remote working directory:") {
            return line.components(separatedBy: "Remote working directory:").last?
                .trimmingCharacters(in: .whitespaces) ?? "/"
        }
        return "/"
    }

    func deleteFile(_ path: String) async throws { try await batch("rm \(q(path))") }
    func removeDir(_ path: String) async throws { try await batch("rmdir \(q(path))") }
    func makeDir(_ path: String) async throws { try await batch("mkdir \(q(path))") }
    func rename(_ from: String, to: String) async throws { try await batch("rename \(q(from)) \(q(to))") }

    func close() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-o", "ControlPath=\(controlDir.path)/cm-%C", "-p", String(conn.port), "-O", "exit", target]
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try? p.run()
    }
}

// MARK: - SMB / WebDAV: macOS bindet den Server als Laufwerk ein

enum NetMount {
    static func mount(_ conn: RemoteConnection, password: String) async throws -> URL {
        var c = URLComponents()
        switch conn.type {
        case .smb: c.scheme = "smb"
        case .webdav: c.scheme = conn.port == 80 ? "http" : "https"
        default: throw RemoteError(message: "Dieser Typ wird nicht eingebunden.")
        }
        c.host = conn.host
        if conn.port != conn.type.defaultPort { c.port = conn.port }
        let share = conn.remotePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        c.path = share.isEmpty ? "" : "/" + share
        guard let url = c.url else { throw RemoteError(message: "Ungültige Serveradresse.") }
        let user = conn.anonymous ? nil : (conn.user.isEmpty ? nil : conn.user)
        let pw = conn.anonymous ? nil : (password.isEmpty ? nil : password)

        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var points: Unmanaged<CFArray>?
                let r = NetFSMountURLSync(url as CFURL, nil, user as CFString?, pw as CFString?, nil, nil, &points)
                if r == 0, let arr = points?.takeRetainedValue() as? [String], let first = arr.first {
                    cont.resume(returning: URL(fileURLWithPath: first))
                } else if r == EEXIST {
                    cont.resume(returning: URL(fileURLWithPath: "/Volumes"))
                } else {
                    let msg = String(cString: strerror(r))
                    cont.resume(throwing: RemoteError(message: "Verbindung fehlgeschlagen (\(r)): \(msg)"))
                }
            }
        }
    }
}

// MARK: - Bearbeitete Server-Dateien automatisch zurückladen

@MainActor
final class RemoteEditWatcher {
    static let shared = RemoteEditWatcher()
    private var timers: [URL: Timer] = [:]

    /// Prüft die lokale Kopie alle 2 Sekunden und lädt sie nach dem Sichern wieder hoch (2 Stunden lang).
    func watch(local: URL, remotePath: String, client: RemoteClient, onUpload: @escaping @MainActor () -> Void) {
        timers[local]?.invalidate()
        var last = (try? local.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        let started = Date()
        timers[local] = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                if Date().timeIntervalSince(started) > 7200 { t.invalidate(); self?.timers[local] = nil; return }
                guard let mod = try? local.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      mod > last else { return }
                last = mod
                Task {
                    try? await client.uploadFile(local, to: remotePath)
                    await MainActor.run { onUpload() }
                }
            }
        }
    }
}

enum TempFiles {
    static func newFolder() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommander", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: - FTPS (explizit & implizit) mit TLS-Sitzungs-Wiederverwendung
// Viele FTPS-Server (z. B. Bambu-Lab-Drucker) verlangen, dass die Datenverbindung die TLS-Sitzung
// der Anmeldung weiterverwendet. Das eingebaute curl von macOS kann das nicht, Python (ftplib) schon.

/// Sucht ein benutzbares Python 3. /usr/bin/python3 ist nur ein Platzhalter von macOS:
/// ohne Apples Befehlszeilenwerkzeuge würde es bloß den Installationsdialog öffnen.
enum PythonFinder {
    static var path: String? {
        if UserDefaults.standard.bool(forKey: "simulateNoPython") { return nil }   // nur zum Testen
        let fm = FileManager.default
        for p in ["/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
                  "/opt/homebrew/bin/python3", "/usr/local/bin/python3"] where fm.isExecutableFile(atPath: p) {
            return p
        }
        let dev = ["/Library/Developer/CommandLineTools/usr/bin/python3",
                   "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"]
        if dev.contains(where: { fm.isExecutableFile(atPath: $0) }) { return "/usr/bin/python3" }
        return nil
    }

    /// Öffnet Apples Dialog zum Installieren der Befehlszeilenwerkzeuge (enthält Python 3).
    static func installAppleTools() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["--install"]
        try? p.run()
    }

    static let downloadPage = URL(string: "https://www.python.org/downloads/macos/")!
}

final class FTPSClient: RemoteClient, @unchecked Sendable {
    private let conn: RemoteConnection
    private let password: String
    private let script: URL
    private let python: String

    init(_ conn: RemoteConnection, password: String) throws {
        self.conn = conn
        self.password = password
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacCommander", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        script = support.appendingPathComponent("ftps_helper.py")
        try Self.helperSource.write(to: script, atomically: true, encoding: .utf8)
        guard let py = PythonFinder.path else {
            throw RemoteError(message: "Für FTPS wird Python 3 benötigt – im Verbindungsfenster auf „Python installieren“ klicken.")
        }
        python = py
    }

    private func config() -> String {
        let anon = conn.anonymous || conn.user.isEmpty
        let cfg: [String: Any] = [
            "host": conn.host, "port": conn.port,
            "user": anon ? "anonymous" : conn.user,
            "password": anon ? "anonymous@" : password,
            "implicit": conn.type == .ftpsImplicit,
            "insecure": conn.allowSelfSigned,
            "passive": conn.passive,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: cfg)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    private func run(_ args: [String]) async throws -> String {
        let r = try await Proc.run(python, ["-I", script.path] + args, stdin: config())
        guard r.status == 0 else {
            let msg = r.err.split(whereSeparator: \.isNewline).last.map(String.init) ?? "FTPS-Fehler (\(r.status))"
            throw RemoteError(message: msg)
        }
        return r.out
    }

    func list(_ path: String) async throws -> [RemoteEntry] { ListingParser.parse(try await run(["list", path])) }
    func downloadFile(_ path: String, to local: URL) async throws { try await run(["get", path, local.path]) }
    func uploadFile(_ local: URL, to path: String) async throws { try await run(["put", local.path, path]) }
    func deleteFile(_ path: String) async throws { try await run(["dele", path]) }
    func removeDir(_ path: String) async throws { try await run(["rmd", path]) }
    func makeDir(_ path: String) async throws { try await run(["mkd", path]) }
    func rename(_ from: String, to: String) async throws { try await run(["rename", from, to]) }
    func home() async throws -> String {
        let p = try await run(["pwd"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? "/" : p
    }

    private static let helperSource = #"""
import ftplib, ssl, sys, json

cfg = json.loads(sys.stdin.read())

class FTPS(ftplib.FTP_TLS):
    implicit = False
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self._sock = None
    @property
    def sock(self):
        return self._sock
    @sock.setter
    def sock(self, value):
        if self.implicit and value is not None and not isinstance(value, ssl.SSLSocket):
            value = self.context.wrap_socket(value, server_hostname=self.host)
        self._sock = value
    def ntransfercmd(self, cmd, rest=None):
        conn, size = ftplib.FTP.ntransfercmd(self, cmd, rest)
        if self._prot_p:
            conn = self.context.wrap_socket(conn, server_hostname=self.host, session=self.sock.session)
        return conn, size

ctx = ssl.create_default_context()
if cfg.get("insecure"):
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
ctx.maximum_version = ssl.TLSVersion.TLSv1_2

f = FTPS(context=ctx)
f.implicit = bool(cfg.get("implicit"))
try:
    f.connect(cfg["host"], int(cfg["port"]), timeout=20)
    if not f.implicit:
        f.auth()
    f.login(cfg["user"], cfg["password"])
    f.prot_p()
    f.set_pasv(bool(cfg.get("passive", True)))
    op, args = sys.argv[1], sys.argv[2:]
    if op == "list":
        lines = []
        f.retrlines("LIST " + args[0] if args[0] not in ("", "/") else "LIST /", lines.append)
        print("\n".join(lines))
    elif op == "get":
        with open(args[1], "wb") as fh:
            f.retrbinary("RETR " + args[0], fh.write)
    elif op == "put":
        with open(args[0], "rb") as fh:
            f.storbinary("STOR " + args[1], fh)
    elif op == "dele":
        f.delete(args[0])
    elif op == "rmd":
        f.rmd(args[0])
    elif op == "mkd":
        f.mkd(args[0])
    elif op == "rename":
        f.rename(args[0], args[1])
    elif op == "pwd":
        print(f.pwd())
    try:
        f.quit()
    except Exception:
        pass
except Exception as e:
    sys.stderr.write(str(e) + "\n")
    sys.exit(1)
"""#
}
