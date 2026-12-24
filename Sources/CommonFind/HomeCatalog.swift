import Foundation
import SearchCore

/// Keep automatic name discovery independent of content extraction and app startup.
@MainActor
final class HomeCatalog {
    let store: ContentIndex
    private let root: URL
    private var watch: FolderWatch?
    private var task: Task<Void, Never>?
    private var pending = Changes()
    private var fallback: Task<Void, Never>?
    private var publish: (([Entry], Bool) -> Void)?

    init(root: URL, database: URL?) {
        self.root = root
        store = ContentIndex(databaseURL: database, homeNamesOnly: true)
    }

    func start(enabled: Bool, force: Bool, publish: @escaping ([Entry], Bool) -> Void) {
        task?.cancel()
        fallback?.cancel()
        watch = nil
        pending = Changes()
        self.publish = publish
        task = Task { [weak self, store, root] in
            do {
                let snapshot = try await store.start(apps: enabled ? [root] : [], folders: [],
                                                     contents: false, speech: false, force: force)
                guard !Task.isCancelled, let self else { return }
                if CommandLine.arguments.contains("--index-status") {
                    print("CommonFind Home: \(snapshot.entries.count) entries, \(await store.scans) scans, \(snapshot.skipped) skipped")
                    fflush(stdout)
                    guard !Task.isCancelled else { return }
                }
                if enabled, let (path, cursor) = snapshot.cursors.first {
                    watch = FolderWatch(path, since: cursor) { [weak self] changes in
                        var batch = changes
                        batch.paths = batch.paths.filter { Scan.homeIncludes($0, root: path.path) }
                        if batch.rescan || !batch.paths.isEmpty { self?.enqueue(batch, path: path) }
                    }
                    if watch == nil {
                        fallback = Task { [weak self] in
                            while !Task.isCancelled {
                                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                                var batch = Changes()
                                batch.rescan = true
                                self?.enqueue(batch, path: path)
                            }
                        }
                    }
                }
                task = nil
                publish(snapshot.entries, snapshot.skipped > 0 || (enabled && watch == nil))
            } catch {
                if !Task.isCancelled { publish([], true) }
            }
        }
    }

    private func enqueue(_ batch: Changes, path: URL) {
        pending.merge(batch)
        guard task == nil else { return }
        task = Task { [weak self, store] in
            guard let self else { return }
            do {
                while pending.rescan || !pending.paths.isEmpty {
                    let changes = pending
                    pending = Changes()
                    let snapshot = try await store.apply(changes, root: path)
                    guard !Task.isCancelled else { return }
                    publish?(snapshot.entries, snapshot.skipped > 0 || watch == nil)
                }
                task = nil
            } catch {
                if !Task.isCancelled, let publish { start(enabled: true, force: true, publish: publish) }
            }
        }
    }
}
