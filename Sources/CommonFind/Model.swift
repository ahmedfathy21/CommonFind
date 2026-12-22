import AppKit
import SearchCore

@MainActor
final class Model: ObservableObject {
    var change = NSPasteboard.general.changeCount
    static let apps = ["/Applications", "/System/Applications"].map { URL(fileURLWithPath: $0) }
    @Published var roots = (UserDefaults.standard.stringArray(forKey: "folders") ?? []).map { URL(fileURLWithPath: $0) }
    @Published var location: URL?
    @Published var query = "" { didSet { update() } }
    @Published var previewVisible = false
    @Published var clipboard = false { didSet { update() } }
    @Published var rows: [Entry] = []
    @Published var selection: String?
    @Published var indexing = false
    @Published var browsing = false
    @Published var skipped = 0
    @Published var browseErrors = 0
    @Published var count = 0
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
        loadFolder()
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
                index = result.entries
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
        if !searching {
            show(location == nil ? index : contents, preserve: preserve)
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
            let candidates = extra
            let worker = Task.detached(priority: .userInitiated) {
                Search.matches(text, in: candidates.isEmpty ? snapshot : candidates + snapshot)
            }
            let hits = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { show(hits, preserve: preserve) }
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
        index = []
        count = 0
        visit(nil)
        save()
    }

    private func save() {
        UserDefaults.standard.set(roots.map(\.path), forKey: "folders")
        refresh()
    }

    func open(_ item: Entry) {
        if let url = item.url {
            if item.kind == .folder { visit(url) }
            else if !NSWorkspace.shared.open(url) { NSSound.beep() }
        } else {
            copy(item)
        }
    }

    func copy(_ item: Entry) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(item.url?.path ?? item.name, forType: .string)
        if clipboard { update() }
    }
}
