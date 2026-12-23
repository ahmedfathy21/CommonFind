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
    private var pendingReveal: Bool?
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
            rebuildText()
            update()
        }
    }
    @Published private(set) var speech = UserDefaults.standard.bool(forKey: "localSpeech")
    @Published var speechError: String?
    private var fullText = ContentIndex(speech: UserDefaults.standard.bool(forKey: "localSpeech"))

    func toggleSpeech() {
        Task {
            if !speech, let error = await Recording.enable() {
                speechError = error
                return
            }
            speech.toggle()
            UserDefaults.standard.set(speech, forKey: "localSpeech")
            fullText = ContentIndex(speech: speech)
            rebuildText()
            update()
        }
    }

    private var textTask: Task<Void, Never>?
    private var recent: [Entry] = []

    private func rebuildText() {
        textTask?.cancel()
        reading = false
        limited = false
        guard searchContents, !roots.isEmpty else {
            fullText = ContentIndex(speech: speech)
            textCount = 0
            return
        }
        let files = roots.flatMap { snapshots[$0]?.entries ?? [] }
        let store = fullText
        reading = true
        textTask = Task(priority: .utility) {
            await store.rebuild(files) { [weak self] count, limited in
                await self?.report(count, limited)
            }
            if !Task.isCancelled { reading = false }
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
    private var snapshots: [URL: Scan] = [:]
    private var pending = Set<URL>()
    private var fallback: Task<Void, Never>?

    func refresh() {
        scanTask?.cancel()
        scanTask = nil
        fallback?.cancel()
        let sources = Set(Self.apps + roots)
        snapshots = snapshots.filter { sources.contains($0.key) }
        watches = sources.compactMap { root in
            FolderWatch(root) { [weak self] in self?.enqueue([root]) }
        }
        watchFailed = watches.count != sources.count
        if watchFailed {
            fallback = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    self?.enqueue(sources)
                }
            }
        }
        pending = []
        enqueue(sources)
        loadFolder(live: true)
    }

    // Changes during a scan are queued for the next pass, never cancelling
    // the running scan. A busy folder cannot starve the initial index.
    private func enqueue(_ sources: Set<URL>) {
        pending.formUnion(sources.intersection(Self.apps + roots))
        guard scanTask == nil else { return }
        indexing = true
        scanTask = Task {
            while !pending.isEmpty {
                let batch = pending
                pending.removeAll()
                for root in batch {
                    let scan = await Self.scan([root], recursive: true)
                    guard !Task.isCancelled else { return }
                    snapshots[root] = scan
                }
                let parts = (Self.apps + roots).compactMap { snapshots[$0] }
                let result = await Task.detached { Scan.combine(parts) }.value
                guard !Task.isCancelled else { return }
                let folders = roots.compactMap { snapshots[$0] }
                let newest = await Task.detached {
                    var seen = Set<String>()
                    return folders.flatMap(\.entries).filter { $0.kind == .file && seen.insert($0.id).inserted }.sorted {
                        ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast)
                    }.prefix(12)
                }.value
                guard !Task.isCancelled else { return }
                recent = Array(newest)
                index = result.entries
                rebuildText()
                count = index.count
                skipped = result.skipped
                if location != nil { loadFolder(live: true) }
                update(preserve: true)
            }
            indexing = false
            scanTask = nil
        }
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
            pendingReveal = nil
        }
        matching = searching
        if !searching {
            show(home ? recent : (location == nil ? index : contents), preserve: preserve)
            return
        }
        let text = query
        let snapshot = index
        if !preserve { rows = []; selection = nil }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            var extra: [Entry] = []
            if clipboard, let value = NSPasteboard.general.string(forType: .string), !value.isEmpty {
                extra = [Entry(clipboard: value)]
            }
            let content = searchContents ? await fullText.hits(text) : [:]
            guard !Task.isCancelled else { return }
            let candidates = extra
            let worker = Task.detached(priority: .userInitiated) {
                Search.matches(text, in: candidates.isEmpty ? snapshot : candidates + snapshot, content: content)
            }
            let hits = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, text == query else { return }
            matching = false
            show(hits, preserve: preserve)
            let moves = pendingMoves
            let action = pendingReveal
            pendingMoves.removeAll()
            pendingReveal = nil
            for offset in moves { move(offset) }
            if let action { activateSelection(reveal: action) }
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
        fullText = ContentIndex(speech: speech)
        textCount = 0
        reading = false
        recent = []
        index = []
        count = 0
        visit(nil)
        save()
    }

    private func save() {
        UserDefaults.standard.set(roots.map(\.path), forKey: "folders")
        refresh()
    }

    func move(_ offset: Int) {
        if matching && rows.isEmpty {
            if pendingReveal == nil && pendingMoves.count < 200 { pendingMoves.append(offset) }
            return
        }
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selection } ?? 0
        selection = rows[max(0, min(rows.count - 1, current + offset))].id
    }

    func activateSelection(reveal: Bool = false) {
        // A fresh query clears the old rows. Keep fast Return/arrow presses
        // until its results arrive, discarding them if the query changes.
        if matching && rows.isEmpty {
            pendingReveal = reveal
            return
        }
        guard let selected else { return }
        if reveal {
            if let url = selected.url { self.reveal(url) }
        } else {
            open(selected)
        }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismissLauncher?()
    }

    func open(_ item: Entry) {
        guard !opening else { return }
        guard let url = item.url else { copy(item); return }
        if item.kind == .folder { visit(url); return }
        opening = true
        let dismiss = dismissLauncher
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let completion: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] app, error in
            Task { @MainActor in
                self?.opening = false
                if error == nil, app != nil { dismiss?() }
                else { NSSound.beep() }
            }
        }
        if item.kind == .app {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: completion)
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
