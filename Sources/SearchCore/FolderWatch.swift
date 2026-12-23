import CoreServices
import Foundation

public struct Changes: Sendable {
    public var paths: Set<String> = []
    public var rescan = false
    public var cursor: UInt64 = 0
    public init() {}
    public mutating func merge(_ batch: Changes) {
        paths.formUnion(batch.paths)
        rescan = rescan || batch.rescan
        cursor = max(cursor, batch.cursor)
    }
}

/// Each root has a separate cursor so a busy folder cannot skip another
/// folder's events. FSEvents paths must be copied before the callback returns.
@MainActor
public final class FolderWatch {
    private final class Callback {
        let changed: @MainActor (Changes) -> Void
        init(_ changed: @escaping @MainActor (Changes) -> Void) { self.changed = changed }
    }

    private var stream: FSEventStreamRef?

    public init?(_ root: URL, since: UInt64 = UInt64.max, changed: @escaping @MainActor (Changes) -> Void) {
        let handler = Callback(changed)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { pointer in
                _ = Unmanaged<Callback>.fromOpaque(pointer!).retain()
                return pointer
            },
            release: { pointer in Unmanaged<Callback>.fromOpaque(pointer!).release() },
            copyDescription: nil)
        let options = UInt32(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents)
        let created = withExtendedLifetime(handler) {
            FSEventStreamCreate(nil, { _, info, count, paths, flags, ids in
                guard let info else { return }
                let recovery = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                    kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped |
                    kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
                let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var batch = Changes()
                for i in 0..<count {
                    if flags[i] & recovery != 0 { batch.rescan = true }
                    if flags[i] & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 { continue }
                    let path = String(cString: names[i])
                    // Ignore the private cache itself, including journal files.
                    if path.contains("/CommonFind/.index/") || path.hasSuffix("/CommonFind/.index") { continue }
                    batch.paths.insert(path)
                    batch.cursor = max(batch.cursor, ids[i])
                }
                guard batch.rescan || !batch.paths.isEmpty else { return }
                let callback = Unmanaged<Callback>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { callback.changed(batch) }
            }, &context, [root.path] as CFArray, since, 0.45, options)
        }
        guard let created else { return nil }
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return nil
        }
        stream = created
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
