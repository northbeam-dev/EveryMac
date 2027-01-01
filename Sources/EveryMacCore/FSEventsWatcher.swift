import CoreServices
import Foundation

/// Real-time filesystem watcher backed by macOS `FSEvents`.
/// Emits batches of changed file paths so the in-memory index stays synchronized instantaneously
/// with minimal CPU overhead (native UTF-8 C strings, 2s kernel coalescing, metadata-noise filtering).
public final class FSEventsWatcher: @unchecked Sendable {
    public struct FileEvent: Sendable {
        public let path: String
        public let flags: FSEventStreamEventFlags

        public var isRemoved: Bool {
            (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved)) != 0
        }

        public var isRenamed: Bool {
            (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed)) != 0
        }

        public var isDirectoryEvent: Bool {
            (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)) != 0
        }

        public var mustRescanSubdirs: Bool {
            (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)) != 0
        }
    }

    /// Structural / content change flags that actually matter to the file index.
    /// Pure xattr / FinderInfo / ownership / inode-meta touches are ignored so Spotlight,
    /// backup tools, and background daemons cannot wake the indexer continuously.
    private static let relevantEventMask: FSEventStreamEventFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagItemCreated |
        kFSEventStreamEventFlagItemRemoved |
        kFSEventStreamEventFlagItemRenamed |
        kFSEventStreamEventFlagItemModified |
        kFSEventStreamEventFlagItemCloned |
        kFSEventStreamEventFlagMustScanSubDirs |
        kFSEventStreamEventFlagRootChanged
    )

    private let queue = DispatchQueue(label: "com.everymac.fsevents", qos: .background)
    private var streamRef: FSEventStreamRef?
    private let onEvents: @Sendable ([FileEvent]) -> Void

    public init(onEvents: @escaping @Sendable ([FileEvent]) -> Void) {
        self.onEvents = onEvents
    }

    deinit {
        stop()
    }

    public func start(paths: [String]) {
        stop()
        let existingPaths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existingPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        // Omit kFSEventStreamCreateFlagUseCFTypes so FSEvents delivers raw `char **` C strings.
        // Converting directly with `String(cString:)` produces native contiguous UTF-8 Swift
        // Strings and completely avoids CFString/NSString ObjC bridging overhead on hot paths.
        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, eventFlags, _ in
            guard let info = clientInfo, numEvents > 0 else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            let cPaths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>?.self)

            var batch: [FileEvent] = []
            batch.reserveCapacity(min(numEvents, 1024))
            let mask = FSEventsWatcher.relevantEventMask
            for i in 0..<numEvents {
                let flags = eventFlags[i]
                if flags != 0 && (flags & mask) == 0 {
                    continue
                }
                guard let cStr = cPaths[i] else { continue }
                batch.append(FileEvent(path: String(cString: cStr), flags: flags))
            }
            if !batch.isEmpty {
                watcher.onEvents(batch)
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existingPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            2.0,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.streamRef = stream
    }

    public func stop() {
        guard let stream = streamRef else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        streamRef = nil
    }
}
