import AppKit
import SearchCore

@MainActor
final class Model: ObservableObject {
    var change = NSPasteboard.general.changeCount
    static let apps = ["/Applications", "/System/Applications"].map { URL(fileURLWithPath: $0) }
    @Published var roots = (UserDefaults.standard.stringArray(forKey: "folders") ?? []).map { URL(fileURLWithPath: $0) }
    @Published var location: URL?
    @Published var query = "" { didSet { if oldValue != query { update() } } }
    @Published private(set) var matching = false
    private var pendingMoves: [Int] = []
    enum SelectionAction { case open, browse, reveal }
    private var pendingAction: SelectionAction?
    var dismissLauncher: (() -> Void)?
    private var opening = false
    @Published var previewVisible = false
    @Published var clipboard = false { didSet { update() } }
    @Published var rows: [Entry] = []
    @Published var selection: String?
    @Published var indexing = false
    @Published var browsing = false
    @Published var skipped = 0
    @Published var browseErrors = 0
    @Published var count = 0
    @Published var home = true
    @Published var reading = false
    @Published var textCount = 0
    @Published var limited = false
    @Published var searchContents = !UserDefaults.standard.bool(forKey: "namesOnly") {
        didSet {
            UserDefaults.standard.set(!searchContents, forKey: "namesOnly")
            configureText()
        }
    }
    @Published private(set) var speech = UserDefaults.standard.bool(forKey: "localSpeech")
    @Published var speechError: String?
    @Published var personalized = !UserDefaults.standard.bool(forKey: "disablePersonalization") {
        didSet {
            UserDefaults.standard.set(!personalized, forKey: "disablePersonalization")
            update()
        }
    }
    @Published var confirmReset = false
    @Published var rankingError: String?

    func resetUsage() {
        Task {
            do {
                try await fullText.clearUsage()
                try await homeCatalog.store.clearUsage()
                update()
            } catch {
                rankingError = "Could not clear saved usage. Please try again."
            }
        }
    }

    @Published var storageError: String?
    private var fullText: ContentIndex
    private static var cacheURL: URL? {
        guard Bundle.main.bundleIdentifier == "org.commonfind.desktop" else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CommonFind/.index/catalog-v1.sqlite")
    }

    let homeURL: URL
    private let homeCatalog: HomeCatalog
    private var discovered: [Entry] = []
    private var explicit: [Entry] = []
    private var places: [Entry] = []
    @Published private(set) var discovering = false
    @Published private(set) var homeLimited = false
    @Published var searchHome = !UserDefaults.standard.bool(forKey: "disableHomeNames") {
        didSet {
            UserDefaults.standard.set(!searchHome, forKey: "disableHomeNames")
            discovered = []
            rebuild()
            update()
            discover(force: false)
        }
    }
    var showingPlaces: Bool { recent.isEmpty }

    init(homeURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeURL = homeURL
        fullText = ContentIndex(databaseURL: Self.cacheURL)
        homeCatalog = HomeCatalog(root: homeURL, database: Self.cacheURL?
            .deletingLastPathComponent().appendingPathComponent("home-names-v1.sqlite"))
    }

    private func discover(force: Bool) {
        discovering = searchHome
        homeLimited = false
        homeCatalog.start(enabled: searchHome, force: force) { [weak self] files, limited in
            guard let self else { return }
            self.discovering = false
            self.homeLimited = self.homeLimited || limited
            self.discovered = files
            self.rebuild()
            if let location = self.location, location == self.homeURL || location.path.hasPrefix(self.homeURL.path + "/") {
                self.loadFolder(live: true)
            }
            self.update(preserve: true)
        }
    }

    private func rebuild() {
        var seen = Set<String>()
        var folders = [URL]()
        if searchHome {
            folders = ["Documents", "Downloads", "Desktop", "Pictures", "Music", "Movies", "Applications"]
                .map { homeURL.appendingPathComponent($0, isDirectory: true) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            folders.append(homeURL)
        }
        places = (folders + roots.map(ContentIndex.physical)).filter { seen.insert($0.path).inserted }.map { Entry(url: $0, kind: .folder) }
        // Home paths are unique within their catalog. Deduplicate only
        // against places and explicit roots, without a full Home path set.
        var merged = places
        merged.reserveCapacity(places.count + explicit.count + discovered.count)
        for item in explicit where !seen.contains(item.id) {
            merged.append(item)
            if !discovered.isEmpty { seen.insert(item.id) }
        }
        for item in discovered where !seen.contains(item.id) { merged.append(item) }
        index = merged
        count = merged.count
    }

    func toggleSpeech() {
        Task {
            if !speech, let error = await Recording.enable() {
                speechError = error
                return
            }
            speech.toggle()
            UserDefaults.standard.set(speech, forKey: "localSpeech")
            configureText()
        }
    }

    private var textTask: Task<Void, Never>?
    private var recent: [Entry] = []

    private func configureText() {
        textTask?.cancel()
        let store = fullText
        textCount = 0
        reading = true
        update()
        textTask = Task(priority: .utility) {
            do {
                try await store.configure(contents: searchContents, speech: speech)
                guard !Task.isCancelled else { return }
                textTask = nil
                drainText()
            } catch {
                reading = false
                storageError = "Could not update the saved content index. Refresh to retry."
            }
        }
    }

    private var pendingDrain = false
    private func drainText() {
        // Keep long OCR and speech tasks running when a different file changes.
        if textTask != nil { pendingDrain = true; return }
        pendingDrain = false
        reading = searchContents && !roots.isEmpty
        limited = false
        guard reading else { textCount = 0; return }
        let store = fullText
        textTask = Task(priority: .utility) {
            await store.extractPending { [weak self] count, limited in
                await self?.report(count, limited)
            }
            guard !Task.isCancelled else { return }
            textTask = nil
            reading = false
            if pendingDrain { drainText() }
        }
    }

    private func report(_ count: Int, _ capped: Bool) {
        guard !Task.isCancelled else { return }
        textCount = count
        limited = capped
        if searching { update(preserve: true) }
    }

    func showHome() {
        home = true
        location = nil
        query = ""
        loadFolder()
    }

    private var index: [Entry] = []
    private var contents: [Entry] = []
    private var scanTask: Task<Void, Never>?
    private var browseTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var selected: Entry? { rows.first { $0.id == selection } }

    @Published var watchFailed = false
    private var watches: [FolderWatch] = []
    private var pending: [URL: Changes] = [:]
    private var fallback: Task<Void, Never>?

    func refresh(force: Bool = true) {
        rebuild()
        update(preserve: true)
        discover(force: force)
        scanTask?.cancel()
        textTask?.cancel()
        textTask = nil
        fallback?.cancel()
        pending = [:]
        watches = []
        indexing = true
        scanTask = Task {
            do {
                let restored = try await fullText.start(apps: Self.apps, folders: roots,
                    contents: searchContents, speech: speech, force: force)
                guard !Task.isCancelled else { return }
                if CommandLine.arguments.contains("--index-status") {
                    print("CommonFind catalog: \(restored.entries.count) entries, \(await fullText.scans) root scans")
                    fflush(stdout)
                }
                accept(restored)
                var unwatched = [URL]()
                for (root, cursor) in restored.cursors {
                    if let watch = FolderWatch(root, since: cursor, changed: { [weak self = self] changes in
                        self?.enqueue(root, changes)
                    }) {
                        watches.append(watch)
                    } else { unwatched.append(root) }
                }
                watchFailed = !unwatched.isEmpty
                if watchFailed {
                    fallback = Task { [weak self = self] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .seconds(30)) } catch { return }
                            var changes = Changes()
                            changes.rescan = true
                            for root in unwatched { self?.enqueue(root, changes) }
                        }
                    }
                }
                scanTask = nil
                indexing = false
                if !pending.isEmpty { processChanges() }
            } catch {
                if !Task.isCancelled { recover() }
            }
        }
    }

    private func recover() {
        scanTask = nil
        indexing = false
        if storageError == nil {
            storageError = "Saved index unavailable. Using memory for this session."
            fullText = ContentIndex()
            refresh()
        } else {
            storageError = "Index update failed. Refresh to retry."
        }
    }

    private func enqueue(_ root: URL, _ changes: Changes) {
        pending[root, default: Changes()].merge(changes)
        if scanTask == nil { processChanges() }
    }

    private func processChanges() {
        indexing = true
        scanTask = Task {
            do {
                while let (root, batch) = pending.first {
                    pending[root] = nil
                    let result = try await fullText.apply(batch, root: root)
                    guard !Task.isCancelled else { return }
                    let affectsFolder = location.map { folder in
                        batch.rescan || batch.paths.contains { path in
                            (path as NSString).deletingLastPathComponent == folder.path ||
                                path == folder.path || folder.path.hasPrefix(path + "/")
                        }
                    } ?? false
                    accept(result, refreshFolder: affectsFolder)
                }
                indexing = false
                scanTask = nil
            } catch {
                if !Task.isCancelled { recover() }
            }
        }
    }

    private func accept(_ result: CatalogSnapshot, refreshFolder: Bool = true) {
        explicit = result.entries
        recent = result.recent
        rebuild()
        skipped = result.skipped
        if refreshFolder && location != nil { loadFolder(live: true) }
        update(preserve: true)
        drainText()
    }

    nonisolated static func scan(_ urls: [URL], recursive: Bool) async -> Scan {
        let task = Task.detached(priority: .userInitiated) { Scan.read(urls, recursive: recursive) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func visit(_ url: URL?) {
        home = false
        location = url
        query = ""
        loadFolder()
    }

    private func loadFolder(live: Bool = false) {
        browseTask?.cancel()
        if !live { contents = [] }
        browseErrors = 0
        browsing = location != nil
        if !live { update() }
        guard let location else { return }
        browseTask = Task {
            let result = await Self.scan([location], recursive: false)
            guard !Task.isCancelled else { return }
            contents = result.entries
            browseErrors = result.skipped
            browsing = false
            if !searching { update(preserve: live) }
        }
    }

    func update(preserve: Bool = false) {
        searchTask?.cancel()
        if !preserve {
            pendingMoves.removeAll()
            pendingAction = nil
        }
        matching = searching
        if !searching {
            show(home ? (showingPlaces ? places : recent) : (location == nil ? index : contents), preserve: preserve)
            return
        }
        let text = query
        let snapshot = index
        if !preserve { rows = []; selection = nil }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(15))
            guard !Task.isCancelled else { return }
            let clipboardText = clipboard ? NSPasteboard.general.string(forType: .string) : nil
            let content = searchContents ? await fullText.hits(text) : [:]
            guard !Task.isCancelled else { return }
            var usage = [String: Double]()
            if personalized {
                do {
                    usage = try await fullText.usageWeights()
                    if searchHome && !discovering {
                        usage.merge(try await homeCatalog.store.usageWeights(), uniquingKeysWith: max)
                    }
                }
                catch { rankingError = "Could not load saved usage. Showing standard results." }
            }
            guard !Task.isCancelled else { return }
            let weights = usage
            let worker = Task.detached(priority: .userInitiated) {
                Search.matches(text, in: snapshot, content: content, usage: weights, clipboard: clipboardText)
            }
            let hits = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, text == query else { return }
            matching = false
            show(hits, preserve: preserve)
            let moves = pendingMoves
            let action = pendingAction
            pendingMoves.removeAll()
            pendingAction = nil
            for offset in moves { move(offset) }
            if let action { activateSelection(action) }
        }
    }

    private func show(_ items: [Entry], preserve: Bool) {
        rows = items
        if preserve, let selection, items.contains(where: { $0.id == selection }) { return }
        selection = items.first?.id
    }

    func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Include in Search"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !(roots + Self.apps).contains(url) { roots.append(url) }
        save()
        visit(panel.urls.first)
    }

    func remove(_ url: URL) {
        roots.removeAll { $0 == url }
        textTask?.cancel()
        textCount = 0
        reading = false
        recent = []
        explicit = []
        rebuild()
        visit(nil)
        save()
    }

    private func save() {
        UserDefaults.standard.set(roots.map(\.path), forKey: "folders")
        refresh(force: false)
    }

    func move(_ offset: Int) {
        if matching && rows.isEmpty {
            if pendingAction == nil && pendingMoves.count < 200 { pendingMoves.append(offset) }
            return
        }
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selection } ?? 0
        selection = rows[max(0, min(rows.count - 1, current + offset))].id
    }

    func activateSelection(_ action: SelectionAction = .open) {
        // A fresh query clears the old rows. Keep fast Return/arrow presses
        // until its results arrive, discarding them if the query changes.
        if matching && rows.isEmpty {
            pendingAction = action
            return
        }
        guard let selected else { return }
        switch action {
        case .open: open(selected)
        case .browse:
            if selected.kind == .folder, let url = selected.url { visit(url) }
        case .reveal:
            if let url = selected.url { reveal(url) }
        }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismissLauncher?()
    }

    func open(_ item: Entry) {
        guard !opening else { return }
        guard let url = item.url else { copy(item); return }
        opening = true
        let dismiss = dismissLauncher
        let learn = personalized && item.kind != .folder
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let completion: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] app, error in
            Task { @MainActor in
                self?.opening = false
                guard error == nil, app != nil else { NSSound.beep(); return }
                dismiss?()
                guard let self, learn, self.personalized else { return }
                do {
                    try await self.fullText.recordOpen(item)
                    if self.searchHome && url.path.hasPrefix(self.homeURL.path + "/") {
                        try await self.homeCatalog.store.recordOpen(item)
                    }
                }
                catch { self.rankingError = "Could not save this launch for ranking." }
            }
        }
        if item.kind == .app {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: completion)
        } else if item.kind == .folder,
                  let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            NSWorkspace.shared.open([url], withApplicationAt: finder, configuration: configuration, completionHandler: completion)
        } else {
            NSWorkspace.shared.open(url, configuration: configuration, completionHandler: completion)
        }
    }

    func copy(_ item: Entry) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(item.url?.path ?? item.name, forType: .string)
        if clipboard { update() }
    }
}
