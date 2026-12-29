import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

enum SheetKind: Identifiable {
    case transfer(move: Bool, sources: [URL], destination: URL)
    case newFolder
    case rename(URL)
    case delete([URL])
    case gotoFolder
    case connectServer
    case info(FileItem)

    var id: String {
        switch self {
        case .transfer(let m, _, _): return m ? "move" : "copy"
        case .newFolder: return "newFolder"
        case .rename: return "rename"
        case .delete: return "delete"
        case .gotoFolder: return "goto"
        case .connectServer: return "connect"
        case .info: return "info"
        }
    }
}

struct ProgressInfo {
    var title: String
    var current: String
    var done: Int
    var total: Int
}

@MainActor
final class AppState: ObservableObject {
    let left: PaneModel
    let right: PaneModel
    @Published var active: Side = .left
    @Published var showHidden = UserDefaults.standard.bool(forKey: "showHidden") {
        didSet {
            UserDefaults.standard.set(showHidden, forKey: "showHidden")
            left.showHidden = showHidden
            right.showHidden = showHidden
        }
    }
    @Published var sheet: SheetKind?
    @Published var progress: ProgressInfo?
    let preview = PreviewModel()
    @Published var showConnections = false

    private var keyMonitor: Any?
    private var cancelRequested = false

    init() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let d = UserDefaults.standard
        let l = d.string(forKey: "leftPath").map { URL(fileURLWithPath: $0) } ?? home
        let r = d.string(forKey: "rightPath").map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: "/Applications")
        left = PaneModel(url: fm.fileExists(atPath: l.path) ? l : home, key: "left")
        right = PaneModel(url: fm.fileExists(atPath: r.path) ? r : home, key: "right")
        let hidden = d.bool(forKey: "showHidden")
        left.showHidden = hidden
        right.showHidden = hidden
    }

    func saveState() {
        // Server-Verbindungen werden nicht gemerkt – nach dem Neustart wieder der lokale Ordner
        if left.currentURL.isFileURL { UserDefaults.standard.set(left.currentURL.path, forKey: "leftPath") }
        if right.currentURL.isFileURL { UserDefaults.standard.set(right.currentURL.path, forKey: "rightPath") }
    }

    var activePane: PaneModel { active == .left ? left : right }
    var otherPane: PaneModel { active == .left ? right : left }

    func pane(_ side: Side) -> PaneModel { side == .left ? left : right }

    /// Macht eine Seite aktiv. Nur bei echtem Wechsel, sonst zeichnet sich das ganze Fenster grundlos neu.
    func activate(_ side: Side) {
        if active != side { active = side }
    }

    /// Wie `activate`, aber erst nach dem Loslassen der Maustaste. Zeichnet sich die Liste neu, solange die
    /// Taste gedrückt ist, setzt SwiftUI die alte Auswahl zurück und der Klick (z. B. mit ⌘) geht verloren.
    func activateAfterClick(_ side: Side) {
        guard active != side else { return }
        PaneModel.afterClick { [weak self] in self?.activate(side) }
    }

    func toggleActive() { active = (active == .left) ? .right : .left }

    // MARK: - Keyboard

    func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handleKey(event) ? nil : event }
        }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        if sheet != nil || progress != nil { return false }
        guard let win = e.window, !(win is NSPanel), win.attachedSheet == nil else {
            return handlePreviewKey(e)
        }
        // Texteingabe (Filterfeld) nicht stören – außer Tab/Escape
        let typing = (win.firstResponder as? NSTextView)?.isFieldEditor == true
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])

        switch e.keyCode {
        case 48 where mods.isEmpty || mods == .shift: // Tab
            if typing { return false }
            toggleActive(); return true
        case 53 where typing: // Escape im Filterfeld
            activePane.filter = ""
            win.makeFirstResponder(nil)
            return true
        default: break
        }
        if typing { return false }
        // Pfeiltasten: Die Liste kann das selbst, „Kurz“ und „Symbole“ nicht
        if mods.isEmpty, win.sheetParent == nil, activePane.viewMode != .details, let arrow = Arrow(rawValue: e.keyCode) {
            activePane.moveSelection(arrow, skipParent: preview.isOpen)
            return true
        }

        switch (e.keyCode, mods) {
        case (99, []): view(); return true              // F3
        case (118, []): edit(); return true             // F4
        case (96, []): askTransfer(move: false); return true // F5
        case (97, []): askTransfer(move: true); return true  // F6
        case (97, .shift), (120, []): askRename(); return true // ⇧F6 / F2
        case (98, []): sheet = .newFolder; return true  // F7
        case (100, []), (51, .command): askDelete(); return true // F8 / ⌘⌫
        case (49, []): // Leertaste
            if e.isARepeat { return true }
            if preview.isOpen { preview.url = nil } else { view() }
            return true
        case (36, []), (76, []): openSelection(); return true // Return
        case (51, []): activePane.goUp(); return true   // Backspace
        case (34, .command): showInfo(); return true     // ⌘I
        case (40, .command): showConnections = true; return true // ⌘K
        case (8, .command): copyToPasteboard(); return true
        case (9, .command): paste(move: false); return true
        case (9, [.command, .option]): paste(move: true); return true
        default: return false
        }
    }

    /// Tasten, während das Vorschaufenster vorne ist: Leertaste schließt, Pfeile blättern in der Dateiliste (wie im Finder)
    private func handlePreviewKey(_ e: NSEvent) -> Bool {
        guard preview.isOpen, e.window is QLPreviewPanel,
              e.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty else { return false }
        if e.keyCode == 49 {
            if !e.isARepeat { preview.url = nil }
            return true
        }
        guard let arrow = Arrow(rawValue: e.keyCode) else { return false }
        if activePane.viewMode == .details, arrow == .left || arrow == .right { return false }
        activePane.moveSelection(arrow, skipParent: true)
        return true
    }

    /// Offene Vorschau zeigt immer die gerade markierte Datei
    func previewFollowsSelection(of pane: PaneModel) {
        guard preview.isOpen else { return }
        PaneModel.afterClick { [weak self] in
            guard let self, self.preview.isOpen, self.activePane === pane,
                  let item = pane.focusedItem, !item.isParent else { return }
            self.preview.show(item, in: pane, delay: .milliseconds(300))
        }
    }

    // MARK: - Aktionen

    func openSelection() {
        guard let item = activePane.focusedItem else { return }
        activePane.open(item)
    }

    func view() {
        guard let item = activePane.focusedItem, !item.isParent else { return }
        if item.isRemote {
            guard !item.isFolderLike else { NSSound.beep(); return }
        }
        preview.show(item, in: activePane)
    }

    /// Ausgewähltes Objekt verstecken / wieder einblenden (wie „chflags hidden“)
    func setHidden(_ hidden: Bool) {
        let pane = activePane
        let items = pane.selectedItems.filter { !$0.isRemote }
        guard !items.isEmpty else { NSSound.beep(); return }
        for item in items {
            if item.name.hasPrefix(".") { continue }   // Punkt-Dateien sind immer versteckt
            var url = item.url
            var values = URLResourceValues()
            values.isHidden = hidden
            do { try url.setResourceValues(values) } catch { showError(error); return }
            if hidden { pane.keepVisible.insert(item.url) }
        }
        pane.reload()
    }

    /// Finder-Tag mit Farbe setzen oder entfernen
    func setTag(_ color: TagColor?, on urls: [URL]) {
        for url in urls {
            do { try TagColor.set(color, on: url) } catch { showError(error); break }
        }
        refreshBoth()
    }

    /// Nach der Rückkehr aus einem anderen Programm: im Finder geänderte Tags und Symbole übernehmen
    func refreshLocal() {
        for pane in [left, right] where !pane.isRemote { pane.reload() }
    }

    func showInfo() {
        let pane = activePane
        if let item = pane.focusedItem, !item.isParent {
            sheet = .info(item)
        } else if pane.currentURL.isFileURL {
            sheet = .info(FileItem(url: pane.currentURL))
        } else {
            NSSound.beep()
        }
    }

    func edit() {
        guard let item = activePane.focusedItem, !item.isParent, !item.isFolderLike else { NSSound.beep(); return }
        let ws = NSWorkspace.shared
        let app = ws.urlForApplication(toOpen: .plainText)
            ?? ws.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
        if item.isRemote {
            activePane.openRemote(item, withApp: app)
            return
        }
        if let app {
            ws.open([item.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            ws.open(item.url)
        }
    }

    func askTransfer(move: Bool) {
        let src = activePane.selectedURLs
        guard !src.isEmpty else { NSSound.beep(); return }
        sheet = .transfer(move: move, sources: src, destination: otherPane.currentURL)
    }

    func askRename() {
        guard let item = activePane.focusedItem, !item.isParent else { NSSound.beep(); return }
        sheet = .rename(item.url)
    }

    func askDelete() {
        let src = activePane.selectedURLs
        guard !src.isEmpty else { NSSound.beep(); return }
        sheet = .delete(src)
    }

    func makeFolder(named name: String) {
        let pane = activePane
        if pane.isRemote {
            guard let client = RemoteRegistry.shared.client(for: pane.currentURL) else { return }
            let path = RemotePath.join(RemotePath.path(of: pane.currentURL), name)
            Task {
                do {
                    try await client.makeDir(path)
                    pane.selectAfterReload(RemotePath.url(pane.currentURL, path: path))
                    pane.reload()
                } catch { showError(error) }
            }
            return
        }
        let url = pane.currentURL.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            activePane.selectAfterReload(url)
            activePane.reload()
        } catch { showError(error) }
    }

    func rename(_ url: URL, to newName: String) {
        guard !newName.isEmpty, newName != url.lastPathComponent else { return }
        if !url.isFileURL {
            guard let client = RemoteRegistry.shared.client(for: url) else { return }
            let from = RemotePath.path(of: url)
            let to = RemotePath.join((from as NSString).deletingLastPathComponent, newName)
            Task {
                do {
                    try await client.rename(from, to: to)
                    activePane.selectAfterReload(RemotePath.url(url, path: to))
                    refreshBoth()
                } catch { showError(error) }
            }
            return
        }
        let dst = url.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: url, to: dst)
            activePane.selectAfterReload(dst)
            refreshBoth()
        } catch { showError(error) }
    }

    func delete(_ urls: [URL], permanently: Bool) {
        if urls.contains(where: { !$0.isFileURL }) {
            let dirs = Set((left.items + right.items).filter(\.isDirectory).map(\.url))
            var clients: [URL: RemoteClient] = [:]
            for u in urls { clients[u] = RemoteRegistry.shared.client(for: u) }
            let c = clients
            runRemote(title: "Lösche auf dem Server…", items: urls) { url in
                guard let client = c[url] else { throw RemoteError(message: "Nicht verbunden") }
                try await client.deleteItem(RemotePath.path(of: url), isDir: dirs.contains(url))
            }
            return
        }
        runBackground(title: permanently ? "Lösche…" : "In den Papierkorb…", items: urls,
                      onDenied: { [weak self] denied in self?.offerAdminDelete(denied, permanently: permanently) }) { url in
            if permanently {
                try FileManager.default.removeItem(at: url)
            } else {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }
    }

    /// Löschen verweigert (Dateien eines anderen Benutzers): mit Administrator-Passwort erledigen.
    private func offerAdminDelete(_ urls: [URL], permanently: Bool) {
        let a = NSAlert()
        a.messageText = "Zugriff verweigert"
        a.informativeText = "„\(urls[0].lastPathComponent)“\(urls.count > 1 ? " und \(urls.count - 1) weitere" : "") gehören einem anderen Benutzer.\n\nMit einem Administrator-Passwort kann MacCommander \(permanently ? "sie endgültig löschen" : "sie in deinen Papierkorb legen")."
        a.addButton(withTitle: permanently ? "Endgültig löschen…" : "In den Papierkorb…")
        a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        progress = ProgressInfo(title: permanently ? "Lösche…" : "In den Papierkorb…", current: urls[0].lastPathComponent, done: 0, total: urls.count)
        Task {
            let r = await AdminAccess.modify(permanently ? .delete : .trash, paths: urls.map(\.path))
            progress = nil
            refreshBoth()
            switch r {
            case .success(let log):
                let left = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
                if !left.isEmpty {
                    showMessage("Nicht gelöscht: \(left.map(\.lastPathComponent).joined(separator: ", "))\n\n" + log.split(separator: "\n").suffix(6).joined(separator: "\n"))
                }
            case .failure(let e):
                if !(e is AdminAccess.CancelledError) { showMessage(e.localizedDescription) }
            }
        }
    }

    func gotoFolder(_ path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        activePane.navigate(to: URL(fileURLWithPath: expanded))
    }

    func connectServer(_ address: String) {
        var a = address.trimmingCharacters(in: .whitespaces)
        if !a.contains("://") { a = "smb://" + a }
        guard let url = URL(string: a) else { NSSound.beep(); return }
        NSWorkspace.shared.open(url)
    }

    func swapPanes() {
        let l = left.currentURL, r = right.currentURL
        left.navigate(to: r)
        right.navigate(to: l)
    }

    func mirrorPane() { otherPane.navigate(to: activePane.currentURL) }

    func refreshBoth() { left.reload(); right.reload() }

    /// Neue E-Mail im Standard-Mailprogramm mit den Dateien als Anhang
    func sendMail(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty, let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: files) else {
            showMessage("Es ist kein E-Mail-Programm eingerichtet."); return
        }
        service.perform(withItems: files)
    }

    /// Druckfenster öffnen. „Abbrechen“ bricht auch die restlichen Dateien ab.
    func printFiles(_ urls: [URL]) {
        let files = urls.filter { $0.isFileURL && !FileItem(url: $0).isFolderLike && $0.pathExtension.lowercased() != "app" }
        guard !files.isEmpty else { showMessage("Bitte zuerst eine Datei zum Drucken auswählen."); return }
        // Erst das Menü schließen lassen, dann das Druckfenster zeigen
        DispatchQueue.main.async { [self] in
            let jobs = Printing.jobs(for: files)
            for op in jobs.operations where !op.run() { return }
            printWithDefaultApp(jobs.others)
        }
    }

    /// Manche Programme drucken dann ohne Druckfenster sofort los, deshalb vorher nachfragen.
    private func printWithDefaultApp(_ files: [URL]) {
        let ws = NSWorkspace.shared
        for (app, docs) in Dictionary(grouping: files, by: { ws.urlForApplication(toOpen: $0) }) {
            let names = docs.map(\.lastPathComponent).joined(separator: ", ")
            guard let app else { showMessage("Kein Programm zum Drucken gefunden für: \(names)"); continue }
            let a = NSAlert()
            a.messageText = "Mit „\(app.deletingPathExtension().lastPathComponent)“ drucken?"
            a.informativeText = "\(names)\n\nDas Programm druckt eventuell sofort, ohne vorher ein Druckfenster zu zeigen."
            a.addButton(withTitle: "Drucken")
            a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { continue }
            let config = NSWorkspace.OpenConfiguration()
            config.isForPrinting = true
            Task {
                do { _ = try await ws.open(docs, withApplicationAt: app, configuration: config) } catch { showError(error) }
            }
        }
    }

    func openTerminal() {
        guard !activePane.isRemote else { NSSound.beep(); return }
        let ws = NSWorkspace.shared
        guard let term = ws.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        ws.open([activePane.currentURL], withApplicationAt: term, configuration: NSWorkspace.OpenConfiguration())
    }

    func revealInFinder() {
        guard !activePane.isRemote else { NSSound.beep(); return }
        let urls = activePane.selectedURLs
        if urls.isEmpty {
            NSWorkspace.shared.open(activePane.currentURL)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    func copyPath() {
        let urls = activePane.selectedURLs
        let text = (urls.isEmpty ? [activePane.currentURL] : urls)
            .map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyToPasteboard() { copyToPasteboard(activePane.selectedURLs) }

    func copyToPasteboard(_ urls: [URL]) {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    func paste(move: Bool) {
        guard let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { NSSound.beep(); return }
        transfer(urls, to: activePane.currentURL, move: move)
    }

    func compress() {
        let urls = activePane.selectedURLs
        guard !urls.isEmpty, !activePane.isRemote else { NSSound.beep(); return }
        let dir = activePane.currentURL
        let baseName = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "Archiv"
        let dest = uniqueURL(dir.appendingPathComponent(baseName + ".zip"))
        progress = ProgressInfo(title: "Komprimiere…", current: dest.lastPathComponent, done: 0, total: 1)
        Task.detached {
            let p = Process()
            p.currentDirectoryURL = dir
            if urls.count == 1 {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, dest.path]
            } else {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                p.arguments = ["-r", "-y", "-q", dest.path] + urls.map(\.lastPathComponent)
            }
            do { try p.run(); p.waitUntilExit() } catch {}
            await MainActor.run { [weak self] in
                self?.progress = nil
                self?.activePane.selectAfterReload(dest)
                self?.refreshBoth()
            }
        }
    }

    // MARK: - Kopieren / Verschieben

    private enum Conflict { case replace, skip, keepBoth, cancel }

    func transfer(_ sources: [URL], to destDir: URL, move: Bool) {
        var plan: [(src: URL, dst: URL, replace: Bool)] = []
        var applyAll: Conflict?
        let exists: (URL) -> Bool = { [unowned self] in self.itemExists($0) }

        for src in sources {
            var dst = destDir.isFileURL
                ? destDir.appendingPathComponent(src.lastPathComponent)
                : RemotePath.url(destDir, path: RemotePath.join(RemotePath.path(of: destDir), src.lastPathComponent))
            if RemotePath.key(src) == RemotePath.key(dst),
               dst.standardizedFileURL.path.hasPrefix(src.standardizedFileURL.path + "/") {
                showMessage("„\(src.lastPathComponent)“ kann nicht in sich selbst kopiert werden.")
                continue
            }
            if dst.standardizedFileURL == src.standardizedFileURL {
                if move { continue }
                dst = uniqueURL(dst, exists: exists)
            }
            var replace = false
            if exists(dst) {
                let (choice, all) = applyAll.map { ($0, true) } ?? askConflict(dst.lastPathComponent, remaining: sources.count > 1)
                if all { applyAll = choice }
                switch choice {
                case .replace: replace = true
                case .skip: continue
                case .keepBoth: dst = uniqueURL(dst, exists: exists)
                case .cancel: return
                }
            }
            plan.append((src, dst, replace))
        }
        guard !plan.isEmpty else { return }

        let title = move ? "Verschiebe…" : "Kopiere…"
        if !destDir.isFileURL || sources.contains(where: { !$0.isFileURL }) {
            transferRemote(plan, move: move, title: title)
            return
        }
        transferLocal(plan, move: move, title: title, mayAskAdmin: true)
    }

    private func transferLocal(_ plan: [(src: URL, dst: URL, replace: Bool)], move: Bool, title: String, mayAskAdmin: Bool) {
        progress = ProgressInfo(title: title, current: "", done: 0, total: plan.count)
        cancelRequested = false
        Task.detached {
            var errors: [String] = []
            var denied: [(src: URL, dst: URL, replace: Bool)] = []
            for (i, step) in plan.enumerated() {
                let cancelled = await MainActor.run { [weak self] () -> Bool in
                    self?.progress?.current = step.src.lastPathComponent
                    self?.progress?.done = i
                    return self?.cancelRequested ?? true
                }
                if cancelled { break }
                do {
                    let fm = FileManager.default
                    if step.replace { try fm.removeItem(at: step.dst) }
                    if move { try fm.moveItem(at: step.src, to: step.dst) }
                    else { try fm.copyItem(at: step.src, to: step.dst) }
                } catch {
                    if mayAskAdmin, AdminAccess.isPermissionError(error), AdminAccess.canOffer(for: step.src) {
                        denied.append((step.src, step.dst, FileManager.default.fileExists(atPath: step.dst.path)))
                    } else {
                        errors.append("\(step.src.lastPathComponent): \(error.localizedDescription)")
                    }
                }
            }
            let errs = errors, retry = denied
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = nil
                self.refreshBoth()
                if !errs.isEmpty { self.showMessage(errs.joined(separator: "\n")) }
                if !retry.isEmpty { self.offerAdminRetry(retry, move: move, title: title) }
            }
        }
    }

    /// Zugriff verweigert (z. B. Dateien eines anderen Benutzers): Passwort abfragen, Zugriff erlauben, nochmal.
    private func offerAdminRetry(_ plan: [(src: URL, dst: URL, replace: Bool)], move: Bool, title: String) {
        let a = NSAlert()
        a.messageText = "Zugriff verweigert"
        a.informativeText = "„\(plan[0].src.lastPathComponent)“\(plan.count > 1 ? " und \(plan.count - 1) weitere" : "") gehören einem anderen Benutzer.\n\nMit einem Administrator-Passwort kann MacCommander \(move ? "sie trotzdem verschieben" : "das Lesen erlauben und es dann erneut versuchen")."
        a.addButton(withTitle: "Zugriff erlauben…")
        a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if move {
            // Verschieben braucht Schreibrechte beim anderen Benutzer: direkt als Administrator verschieben
            Task {
                let r = await AdminAccess.modify(.move, paths: plan.flatMap { [$0.src.path, $0.dst.path] })
                refreshBoth()
                switch r {
                case .success(let log):
                    let left = plan.filter { FileManager.default.fileExists(atPath: $0.src.path) }
                    if !left.isEmpty {
                        showMessage("Nicht verschoben: \(left.map(\.src.lastPathComponent).joined(separator: ", "))\n\n" + log.split(separator: "\n").suffix(6).joined(separator: "\n"))
                    }
                case .failure(let e):
                    if !(e is AdminAccess.CancelledError) { showMessage(e.localizedDescription) }
                }
            }
            return
        }
        Task {
            switch await AdminAccess.grantRead(plan.map(\.src)) {
            case .success:
                refreshBoth()
                transferLocal(plan, move: move, title: title, mayAskAdmin: false)
            case .failure(let e):
                if !(e is AdminAccess.CancelledError) { showMessage(e.localizedDescription) }
            }
        }
    }

    /// Netzlaufwerk ohne Zugriff: mit Benutzer und Passwort anmelden, Benutzerordner in dieser Seite öffnen.
    func networkLogin(for url: URL) {
        guard let host = NetworkLogin.host(of: url) else { showMessage("Server nicht erkannt."); return }
        guard let cred = NetworkLogin.askCredentials(host: host) else { return }
        let pane = activePane
        pane.isLoading = true
        Task {
            do {
                let mount = try await NetworkLogin.mount(host: host, user: cred.user, password: cred.password)
                pane.isLoading = false
                pane.navigate(to: mount)
            } catch {
                pane.isLoading = false
                if !(error is AdminAccess.CancelledError) { showMessage(error.localizedDescription) }
            }
        }
    }

    /// Ordner eines anderen Benutzers öffnen: Passwort abfragen und Lesen erlauben.
    func allowAdminAccess(for url: URL) {
        let pane = activePane.currentURL == url ? activePane : (left.currentURL == url ? left : right)
        pane.isLoading = true
        Task {
            let result = await AdminAccess.grantRead([url])
            pane.isLoading = false
            switch result {
            case .success:
                refreshBoth()
                if !AdminAccess.readable(url) { showMessage(AdminAccess.stillBlockedMessage(url)) }
            case .failure(let e):
                if !(e is AdminAccess.CancelledError) { showMessage(e.localizedDescription) }
            }
        }
    }

    func cancelOperation() { cancelRequested = true }

    /// Gibt es die Datei schon? Lokal über das Dateisystem, auf dem Server über die angezeigte Liste.
    private func itemExists(_ url: URL) -> Bool {
        if url.isFileURL { return FileManager.default.fileExists(atPath: url.path) }
        let dir = url.deletingLastPathComponent()
        for p in [left, right] where RemotePath.key(p.currentURL) == RemotePath.key(url)
            && RemotePath.path(of: p.currentURL) == RemotePath.path(of: dir) {
            return p.items.contains { $0.name == url.lastPathComponent && !$0.isParent }
        }
        return false
    }

    /// Kopieren/Verschieben, wenn ein Server beteiligt ist
    private func transferRemote(_ plan: [(src: URL, dst: URL, replace: Bool)], move: Bool, title: String) {
        let dirs = Set((left.items + right.items).filter(\.isDirectory).map(\.url))
        var clients: [String: RemoteClient] = [:]
        for step in plan {
            for u in [step.src, step.dst] where !u.isFileURL {
                clients[RemotePath.key(u)] = RemoteRegistry.shared.client(for: u)
            }
        }
        let c = clients
        progress = ProgressInfo(title: title, current: "", done: 0, total: plan.count)
        cancelRequested = false
        Task.detached {
            var errors: [String] = []
            for (i, step) in plan.enumerated() {
                let cancelled = await MainActor.run { [weak self] () -> Bool in
                    self?.progress?.current = step.src.lastPathComponent
                    self?.progress?.done = i
                    return self?.cancelRequested ?? true
                }
                if cancelled { break }
                do {
                    let srcDir: Bool = {
                        if step.src.isFileURL {
                            var d: ObjCBool = false
                            FileManager.default.fileExists(atPath: step.src.path, isDirectory: &d)
                            return d.boolValue
                        }
                        return dirs.contains(step.src)
                    }()
                    let srcClient = step.src.isFileURL ? nil : c[RemotePath.key(step.src)]
                    let dstClient = step.dst.isFileURL ? nil : c[RemotePath.key(step.dst)]
                    if !step.src.isFileURL && srcClient == nil || !step.dst.isFileURL && dstClient == nil {
                        throw RemoteError(message: "Nicht verbunden")
                    }
                    let srcPath = RemotePath.path(of: step.src), dstPath = RemotePath.path(of: step.dst)

                    if step.replace {
                        if let dc = dstClient { try? await dc.deleteItem(dstPath, isDir: srcDir) }
                        else { try? FileManager.default.removeItem(at: step.dst) }
                    }
                    switch (srcClient, dstClient) {
                    case (nil, let dc?):            // Mac → Server
                        try await dc.uploadItem(step.src, to: dstPath)
                        if move { try FileManager.default.removeItem(at: step.src) }
                    case (let sc?, nil):            // Server → Mac
                        try await sc.downloadItem(srcPath, isDir: srcDir, to: step.dst)
                        if move { try await sc.deleteItem(srcPath, isDir: srcDir) }
                    case (let sc?, let dc?):        // Server → Server
                        if move && sc === dc {
                            try await sc.rename(srcPath, to: dstPath)
                        } else {
                            let tmp = TempFiles.newFolder().appendingPathComponent(step.src.lastPathComponent)
                            try await sc.downloadItem(srcPath, isDir: srcDir, to: tmp)
                            try await dc.uploadItem(tmp, to: dstPath)
                            try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent())
                            if move { try await sc.deleteItem(srcPath, isDir: srcDir) }
                        }
                    case (nil, nil):
                        break
                    }
                } catch {
                    errors.append("\(step.src.lastPathComponent): \(error.localizedDescription)")
                }
            }
            let errs = errors
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = nil
                self.refreshBoth()
                if !errs.isEmpty { self.showMessage(errs.joined(separator: "\n")) }
            }
        }
    }

    private func runRemote(title: String, items: [URL], _ op: @escaping @Sendable (URL) async throws -> Void) {
        progress = ProgressInfo(title: title, current: "", done: 0, total: items.count)
        cancelRequested = false
        Task.detached {
            var errors: [String] = []
            var denied: [URL] = []
            for (i, url) in items.enumerated() {
                let cancelled = await MainActor.run { [weak self] () -> Bool in
                    self?.progress?.current = url.lastPathComponent
                    self?.progress?.done = i
                    return self?.cancelRequested ?? true
                }
                if cancelled { break }
                do { try await op(url) } catch { errors.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
            let errs = errors
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = nil
                self.refreshBoth()
                if !errs.isEmpty { self.showMessage(errs.joined(separator: "\n")) }
            }
        }
    }

    private func runBackground(title: String, items: [URL], onDenied: (@MainActor ([URL]) -> Void)? = nil,
                               _ op: @escaping @Sendable (URL) throws -> Void) {
        progress = ProgressInfo(title: title, current: "", done: 0, total: items.count)
        cancelRequested = false
        Task.detached {
            var errors: [String] = []
            var denied: [URL] = []
            for (i, url) in items.enumerated() {
                let cancelled = await MainActor.run { [weak self] () -> Bool in
                    self?.progress?.current = url.lastPathComponent
                    self?.progress?.done = i
                    return self?.cancelRequested ?? true
                }
                if cancelled { break }
                do { try op(url) } catch {
                    if onDenied != nil, AdminAccess.isPermissionError(error), AdminAccess.canOffer(for: url) {
                        denied.append(url)
                    } else {
                        errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                    }
                }
            }
            let errs = errors, den = denied
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = nil
                self.refreshBoth()
                if !errs.isEmpty { self.showMessage(errs.joined(separator: "\n")) }
                if !den.isEmpty { onDenied?(den) }
            }
        }
    }

    private func askConflict(_ name: String, remaining: Bool) -> (Conflict, Bool) {
        let a = NSAlert()
        a.messageText = "„\(name)“ existiert bereits."
        a.informativeText = "Was soll passieren?"
        a.addButton(withTitle: "Ersetzen")
        a.addButton(withTitle: "Beide behalten")
        a.addButton(withTitle: "Überspringen")
        a.addButton(withTitle: "Abbrechen")
        if remaining {
            a.showsSuppressionButton = true
            a.suppressionButton?.title = "Für alle weiteren übernehmen"
        }
        let r = a.runModal()
        let all = a.suppressionButton?.state == .on
        switch r {
        case .alertFirstButtonReturn: return (.replace, all)
        case .alertSecondButtonReturn: return (.keepBoth, all)
        case .alertThirdButtonReturn: return (.skip, all)
        default: return (.cancel, false)
        }
    }

    func uniqueURL(_ url: URL, exists: ((URL) -> Bool)? = nil) -> URL {
        let exists = exists ?? { FileManager.default.fileExists(atPath: $0.path) }
        guard exists(url) else { return url }
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let name = n == 1 ? "\(base) Kopie" : "\(base) Kopie \(n)"
            let candidate = dir.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    func showError(_ error: Error) { showMessage(error.localizedDescription) }

    func showMessage(_ text: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "Fehler"
        a.informativeText = text
        a.runModal()
    }
}
