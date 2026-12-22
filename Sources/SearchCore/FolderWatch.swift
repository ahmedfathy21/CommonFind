import CoreServices
import Foundation

/// One stream per search root. FSEvents batches bursts on the main queue.
@MainActor
public final class FolderWatch {
    private final class Callback {
        let changed: @MainActor () -> Void
        init(_ changed: @escaping @MainActor () -> Void) { self.changed = changed }
    }

    private var stream: FSEventStreamRef?

    public init?(_ root: URL, changed: @escaping @MainActor () -> Void) {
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
            FSEventStreamCreate(nil, { _, info, count, _, flags, _ in
                guard let info else { return }
                // Content-only writes don't change a filename index. Include dropped
                // events and root changes so a rescan can recover the whole tree.
                let mask = UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved |
                    kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagMustScanSubDirs |
                    kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount |
                    kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagItemChangeOwner)
                guard (0..<count).contains(where: { flags[$0] & mask != 0 }) else { return }
                let callback = Unmanaged<Callback>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { callback.changed() }
            }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.45, options)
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
