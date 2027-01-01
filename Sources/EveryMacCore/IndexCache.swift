import Foundation

/// Compact binary cache for persisting the indexed `FileEntry` list to disk.
/// Uses chunked streaming writes (`withUTF8`) so saving 500k+ entries uses ~1 MB peak RAM
/// instead of allocating hundreds of megabytes of temporary buffers.
public final class IndexCache: Sendable {
    private static let magic: UInt32 = 0x4556_4D43 // "EVMC"
    private static let formatVersion: UInt32 = 1
    private static let writeFlushThreshold = 1024 * 1024 // 1 MB chunk buffer

    public let cacheFileURL: URL

    public init(cacheFileURL: URL? = nil) {
        if let custom = cacheFileURL {
            self.cacheFileURL = custom
        } else {
            let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.cacheFileURL = cachesDir
                .appendingPathComponent("EveryMac", isDirectory: true)
                .appendingPathComponent("index.v1.bin")
        }
    }

    public func save(entries: [FileEntry]) throws {
        let dir = cacheFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let tmpURL = dir.appendingPathComponent(".\(cacheFileURL.lastPathComponent).\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tmpURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmpURL)

        var succeeded = false
        defer {
            try? handle.close()
            if !succeeded {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }

        var buffer = Data()
        buffer.reserveCapacity(Self.writeFlushThreshold + 4096)

        func flushIfNeeded(force: Bool = false) throws {
            if force ? !buffer.isEmpty : buffer.count >= Self.writeFlushThreshold {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }

        appendUInt32(&buffer, Self.magic)
        appendUInt32(&buffer, Self.formatVersion)
        appendUInt32(&buffer, UInt32(entries.count))

        for entry in entries {
            var path = entry.path
            path.withUTF8 { utf8 in
                appendUInt32(&buffer, UInt32(utf8.count))
                if let base = utf8.baseAddress, !utf8.isEmpty {
                    buffer.append(base, count: utf8.count)
                }
            }

            var name = entry.name
            name.withUTF8 { utf8 in
                let clamped = min(utf8.count, Int(UInt16.max))
                appendUInt16(&buffer, UInt16(clamped))
                if let base = utf8.baseAddress, clamped > 0 {
                    buffer.append(base, count: clamped)
                }
            }

            var parent = entry.parentPath
            parent.withUTF8 { utf8 in
                appendUInt32(&buffer, UInt32(utf8.count))
                if let base = utf8.baseAddress, !utf8.isEmpty {
                    buffer.append(base, count: utf8.count)
                }
            }

            buffer.append(entry.isDirectory ? 1 : 0)
            appendInt64(&buffer, entry.size)
            appendInt64(&buffer, entry.modifiedTimestamp)

            try flushIfNeeded()
        }

        try flushIfNeeded(force: true)
        try handle.close()

        // Atomic replacement on APFS/HFS+
        if rename(tmpURL.path, cacheFileURL.path) != 0 {
            _ = try FileManager.default.replaceItemAt(cacheFileURL, withItemAt: tmpURL)
        }
        succeeded = true
    }

    public func load() -> [FileEntry]? {
        guard let data = try? Data(contentsOf: cacheFileURL, options: .mappedIfSafe) else {
            return nil
        }

        return data.withUnsafeBytes { rawBuffer -> [FileEntry]? in
            guard rawBuffer.count >= 12 else { return nil }
            var offset = 0

            func readUInt32() -> UInt32? {
                guard offset + 4 <= rawBuffer.count else { return nil }
                let value = rawBuffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian
                offset += 4
                return value
            }

            func readUInt16() -> UInt16? {
                guard offset + 2 <= rawBuffer.count else { return nil }
                let value = rawBuffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian
                offset += 2
                return value
            }

            func readInt64() -> Int64? {
                guard offset + 8 <= rawBuffer.count else { return nil }
                let value = rawBuffer.loadUnaligned(fromByteOffset: offset, as: Int64.self).littleEndian
                offset += 8
                return value
            }

            func readString(length: Int) -> String? {
                guard length >= 0, offset + length <= rawBuffer.count else { return nil }
                let slice = UnsafeRawBufferPointer(rebasing: rawBuffer[offset..<(offset + length)])
                offset += length
                return String(decoding: slice, as: UTF8.self)
            }

            guard readUInt32() == Self.magic,
                  readUInt32() == Self.formatVersion,
                  let count = readUInt32()
            else {
                return nil
            }

            var entries: [FileEntry] = []
            entries.reserveCapacity(Int(count))

            for _ in 0..<count {
                guard let pathLen = readUInt32(),
                      let path = readString(length: Int(pathLen)),
                      let nameLen = readUInt16(),
                      let name = readString(length: Int(nameLen)),
                      let parentLen = readUInt32(),
                      let parent = readString(length: Int(parentLen)),
                      offset + 1 <= rawBuffer.count
                else {
                    return nil
                }
                let isDir = rawBuffer[offset] != 0
                offset += 1

                guard let size = readInt64(),
                      let mtime = readInt64()
                else {
                    return nil
                }

                entries.append(
                    FileEntry(
                        path: path,
                        name: name,
                        parentPath: parent,
                        isDirectory: isDir,
                        size: size,
                        modifiedTimestamp: mtime
                    )
                )
            }

            return entries
        }
    }

    private func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private func appendInt64(_ data: inout Data, _ value: Int64) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
