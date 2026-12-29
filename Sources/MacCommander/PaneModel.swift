import AppKit
import SwiftUI

/// Pfeiltasten (Rohwert = Tastencode)
enum Arrow: UInt16 { case left = 123, right, down, up }

enum Side: Hashable { case left, right }

enum ViewMode: String, CaseIterable {
    case details, brief, icons
    var symbol: String {
        switch self {
        case .details: return "list.bullet"
        case .brief: return "list.bullet.indent"
        case .icons: return "square.grid.2x2"
        }
    }
    var title: String {
        switch self {
        case .details: return "Liste mit Details"
        case .brief: return "Kurze Liste"
        case .icons: return "Symbole"
        }
    }
}

@MainActor
final class PaneModel: ObservableObject {
    struct Tab: Identifiable, Equatable {
        let id = UUID()
        var url: URL
        var back: [URL] = []
        var forward: [URL] = []
    }

    @Published var tabs: [Tab]
    @Published var activeTabID: UUID
    @Published private(set) var items: [FileItem] = [] { didSet { selectedCache = nil } }
    @Published var selection = Set<URL>() {
        didSet {
            selectedCache = nil
            if !settingProgrammatically { userChangedSelection = true }
        }
    }
    /// Ausgewählte Dateien, nur einmal je Änderung berechnet (wird beim Zeichnen mehrfach gebraucht)
    private var selectedCache: [FileItem]?
    /// Wird gesetzt, wenn der Benutzer die Auswahl geändert hat (nicht beim Neuladen).
    var userChangedSelection = false
    private var settingProgrammatically = false

    private func setSelection(_ s: Set<URL>) {
        settingProgrammatically = true
        selection = s
        settingProgrammatically = false
    }
    @Published var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)] {
        didSet { applySortAndFilter() }
    }
    @Published var filter = "" { didSet { applySortAndFilter() } }
    @Published var showHidden = false { didSet { if oldValue != showHidden { reload() } } }
    @Published var loadError: String?
    @Published private(set) var freeSpace: Int64 = 0
    @Published private(set) var volumeName: String = ""
    @Published var isLoading = false
    @Published var viewMode: ViewMode {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode." + storageKey) }
    }
    private let storageKey: String

    private var allItems: [FileItem] = []
    /// Gerade versteckte Objekte bleiben (gedimmt) sichtbar, bis der Ordner gewechselt wird
    var keepVisible = Set<URL>()
    private var generation = 0
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadPending = false
    private var pendingSelect: URL?

    init(url: URL, key: String) {
        storageKey = key
        viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode." + key) ?? "") ?? .details
        let t = Tab(url: url)
        tabs = [t]
        activeTabID = t.id
        reload()
    }

    // MARK: - Tabs

    var currentIndex: Int { tabs.firstIndex { $0.id == activeTabID } ?? 0 }
    var currentURL: URL { tabs[currentIndex].url }
    var canGoBack: Bool { !tabs[currentIndex].back.isEmpty }
    var canGoForward: Bool { !tabs[currentIndex].forward.isEmpty }
    var isRemote: Bool { !currentURL.isFileURL }

    /// Anzeigename für einen Ordner (Tab-Titel, Pfadzeile)
    func title(for url: URL) -> String {
        if !url.isFileURL {
            return RemotePath.isRoot(url) ? RemoteRegistry.shared.name(for: url) : url.lastPathComponent
        }
        return url.path == "/" ? "/" : FileManager.default.displayName(atPath: url.path)
    }

    /// Pfadzeile: alle Ordner von der Wurzel bis zum aktuellen
    func breadcrumb() -> [(name: String, url: URL)] {
        var result: [(String, URL)] = []
        var u = currentURL
        while true {
            result.insert((title(for: u), u), at: 0)
            if u.isFileURL ? u.path == "/" : RemotePath.isRoot(u) { break }
            u = u.deletingLastPathComponent()
        }
        return result
    }

    func newTab(_ url: URL? = nil) {
        let t = Tab(url: url ?? currentURL)
        tabs.insert(t, at: currentIndex + 1)
        activeTabID = t.id
        reload()
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: i)
        if id == activeTabID {
            activeTabID = tabs[min(i, tabs.count - 1)].id
            setSelection([])
            reload()
        }
    }

    func closeCurrentTab() { closeTab(activeTabID) }

    func selectTab(_ id: UUID) {
        guard id != activeTabID else { return }
        activeTabID = id
        setSelection([])
        reload()
    }

    func selectNextTab() {
        guard tabs.count > 1 else { return }
        selectTab(tabs[(currentIndex + 1) % tabs.count].id)
    }

    // MARK: - Navigation

    func navigate(to url: URL, select: URL? = nil, record: Bool = true) {
        let url = url.isFileURL ? url.standardizedFileURL : url
        guard url != currentURL else { return }
        if url.isFileURL {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                NSSound.beep(); return
            }
        } else if RemoteRegistry.shared.client(for: url) == nil {
            NSSound.beep(); return
        }
        let i = currentIndex
        if record {
            tabs[i].back.append(currentURL)
            tabs[i].forward.removeAll()
        }
        tabs[i].url = url
        if !url.isFileURL { allItems = []; isLoading = true }
        keepVisible = []
        filter = ""
        setSelection([])
        pendingSelect = select
        reload()
    }

    func goBack() {
        let i = currentIndex
        guard let prev = tabs[i].back.popLast() else { return }
        tabs[i].forward.append(currentURL)
        navigate(to: prev, record: false)
    }

    func goForward() {
        let i = currentIndex
        guard let next = tabs[i].forward.popLast() else { return }
        tabs[i].back.append(currentURL)
        navigate(to: next, record: false)
    }

    func goUp() {
        let cur = currentURL
        guard cur.isFileURL ? cur.path != "/" : !RemotePath.isRoot(cur) else { return }
        navigate(to: cur.deletingLastPathComponent(), select: cur)
    }

    func open(_ item: FileItem) {
        if item.isParent { goUp(); return }
        if item.isFolderLike {
            navigate(to: item.isSymlink && !item.isRemote ? item.url.resolvingSymlinksInPath() : item.url)
        } else if item.isRemote {
            openRemote(item)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    /// Server-Datei: herunterladen, öffnen und nach dem Sichern automatisch zurückladen
    func openRemote(_ item: FileItem, withApp app: URL? = nil) {
        guard let client = RemoteRegistry.shared.client(for: item.url) else { NSSound.beep(); return }
        let path = RemotePath.path(of: item.url)
        let local = TempFiles.newFolder().appendingPathComponent(item.name)
        isLoading = true
        Task {
            do {
                try await client.downloadFile(path, to: local)
                isLoading = false
                if let app {
                    NSWorkspace.shared.open([local], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
                } else {
                    NSWorkspace.shared.open(local)
                }
                RemoteEditWatcher.shared.watch(local: local, remotePath: path, client: client) { [weak self] in
                    self?.reload()
                }
            } catch {
                isLoading = false
                loadError = error.localizedDescription
            }
        }
    }

    /// Lädt eine Server-Datei in einen temporären Ordner (für Vorschau)
    func downloadTemp(_ item: FileItem) async -> URL? {
        guard let client = RemoteRegistry.shared.client(for: item.url) else { return nil }
        let local = TempFiles.newFolder().appendingPathComponent(item.name)
        do {
            try await client.downloadFile(RemotePath.path(of: item.url), to: local)
            return local
        } catch {
            loadError = error.localizedDescription
            return nil
        }
    }

    // MARK: - Selection helpers

    var selectedItems: [FileItem] {
        if let selectedCache { return selectedCache }
        let result = selection.isEmpty ? [] : items.filter { selection.contains($0.id) && !$0.isParent }
        selectedCache = result
        return result
    }

    var selectedURLs: [URL] { selectedItems.map(\.url) }

    var focusedItem: FileItem? {
        items.first { selection.contains($0.id) }
    }

    /// Fläche dieser Seite im Fenster (zum Finden der Liste) und Breite der Symbolansicht
    weak var area: MouseDownDetector.DetectorView?
    var gridWidth: CGFloat = 0
    /// „Kurz“/„Symbole“: rollt eine Datei ins Bild
    var scrollGrid: ((URL) -> Void)?

    /// Spalten in „Kurz“/„Symbole“ (gleiche Maße wie in PaneView.fileGrid)
    private var gridColumns: Int {
        let (minimum, spacing): (CGFloat, CGFloat) = viewMode == .icons ? (100, 6) : (210, 4)
        return max(1, Int((gridWidth + spacing) / (minimum + spacing)))
    }

    /// Markierung mit den Pfeiltasten weiterrücken. `skipParent`: nicht auf „..“ springen (dafür gibt es keine Vorschau).
    func moveSelection(_ arrow: Arrow, skipParent: Bool) {
        let first = skipParent && items.first?.isParent == true ? 1 : 0
        guard items.count > first else { return }
        let marked = items.indices.filter { selection.contains(items[$0].id) }
        let columns = viewMode == .details ? 1 : gridColumns
        let new: Int
        switch arrow {
        case .down: new = marked.last.map { $0 + columns } ?? first
        case .right: new = marked.last.map { $0 + 1 } ?? first
        case .up: new = marked.first.map { $0 - columns } ?? first
        case .left: new = marked.first.map { $0 - 1 } ?? first
        }
        guard new >= first, new < items.count else { return }
        let id = items[new].id
        if viewMode == .details, let table = area?.table, new < table.numberOfRows {
            // Über die Tabelle selbst markieren: Nur `selection` zu setzen ließ die alte Zeile mit markiert.
            table.selectRowIndexes([new], byExtendingSelection: false)
            table.scrollRowToVisible(new)
        } else {
            selection = [id]
            scrollGrid?(id)
        }
    }

    // MARK: - Loading

    func reload() {
        generation += 1
        let gen = generation
        let url = currentURL
        let hidden = showHidden
        if !url.isFileURL {
            reloadRemote(url, hidden: hidden, gen: gen)
            return
        }
        Task.detached(priority: .userInitiated) {
            let result: Result<[FileItem], Error> = Result { try PaneModel.load(url, showHidden: true) }
            let free = PaneModel.volumeInfo(url)
            PaneModel.afterClick { [weak self] in
                guard let self, gen == self.generation else { return }
                self.freeSpace = free.free
                self.volumeName = free.name
                switch result {
                case .success(let list):
                    self.loadError = nil
                    self.allItems = list
                case .failure(let err):
                    self.loadError = err.localizedDescription
                    self.allItems = []
                }
                self.applySortAndFilter()
                self.fixSelection()
                self.watch(url)
            }
        }
    }

    /// Führt etwas erst aus, wenn keine Maustaste mehr gedrückt ist. Würde die Liste mitten im Klick neu geladen,
    /// ginge die gerade gemachte Markierung verloren (siehe AppState.activateAfterClick).
    nonisolated static func afterClick(_ action: @escaping @MainActor () -> Void) {
        RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated(action) }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func reloadRemote(_ url: URL, hidden: Bool, gen: Int) {
        watcher?.cancel()
        watcher = nil
        freeSpace = 0
        volumeName = RemoteRegistry.shared.name(for: url)
        guard let client = RemoteRegistry.shared.client(for: url) else {
            loadError = "Nicht verbunden. Bitte über „Verbindungen“ neu verbinden."
            allItems = []
            applySortAndFilter()
            return
        }
        isLoading = true
        Task {
            let result: Result<[RemoteEntry], Error>
            do { result = .success(try await client.list(RemotePath.path(of: url))) }
            catch { result = .failure(error) }
            PaneModel.afterClick { [weak self] in
                guard let self else { return }
                guard gen == self.generation else { return }
                self.isLoading = false
                switch result {
                case .success(let entries):
                    self.loadError = nil
                    self.allItems = entries.filter { hidden || !$0.name.hasPrefix(".") }.map { FileItem(remote: $0, in: url) }
                case .failure(let err):
                    self.loadError = err.localizedDescription
                    self.allItems = []
                }
                self.applySortAndFilter()
                self.fixSelection()
            }
        }
    }

    nonisolated static func load(_ url: URL, showHidden: Bool) throws -> [FileItem] {
        let opts: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: FileItem.resourceKeys, options: opts)
        return urls.map { FileItem(url: $0) }
    }

    nonisolated static func volumeInfo(_ url: URL) -> (free: Int64, name: String) {
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeNameKey])
        let free = v?.volumeAvailableCapacityForImportantUsage ?? Int64(v?.volumeAvailableCapacity ?? 0)
        return (free, v?.volumeName ?? "")
    }

    private func applySortAndFilter() {
        var list = allItems
        if !showHidden {
            list = list.filter { !$0.isHidden || keepVisible.contains($0.url) }
        }
        let f = filter.trimmingCharacters(in: .whitespaces)
        if !f.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(f) }
        }
        let folders = list.filter(\.isFolderLike).sorted(using: sortOrder)
        let files = list.filter { !$0.isFolderLike }.sorted(using: sortOrder)
        var result: [FileItem] = []
        let atRoot = currentURL.isFileURL ? currentURL.path == "/" : RemotePath.isRoot(currentURL)
        if !atRoot { result.append(.parent(of: currentURL)) }
        result += folders + files
        items = result
    }

    private func fixSelection() {
        let ids = Set(items.map(\.id))
        let target = pendingSelect.map { $0.resolvingSymlinksInPath().path }
        if let target, let match = items.first(where: { !$0.isParent && $0.url.resolvingSymlinksInPath().path == target }) {
            setSelection([match.id])
        } else {
            setSelection(selection.intersection(ids))
        }
        pendingSelect = nil
        if selection.isEmpty, let first = items.first { setSelection([first.id]) }
    }

    func selectAfterReload(_ url: URL) { pendingSelect = url }

    // MARK: - Watching

    private func watch(_ url: URL) {
        watcher?.cancel()
        watcher = nil
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .link], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        watcher = src
    }

    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                self?.reloadPending = false
                self?.reload()
            }
        }
    }
}
