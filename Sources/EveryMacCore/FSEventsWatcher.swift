import CoreServices
import Foundation

/// Real-time filesystem watcher backed by macOS `FSEvents`.
/// Emits batches of changed file paths so the in-memory index stays synchronized instantaneously.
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

    private let queue = DispatchQueue(label: "com.everymac.fsevents", qos: .utility)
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

        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, eventFlags, _ in
            guard let info = clientInfo else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            guard let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] else {
                return
            }

            var batch: [FileEvent] = []
            batch.reserveCapacity(numEvents)
            for i in 0..<numEvents {
                batch.append(FileEvent(path: cfArray[i], flags: eventFlags[i]))
            }
            if !batch.isEmpty {
                watcher.onEvents(batch)
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existingPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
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
