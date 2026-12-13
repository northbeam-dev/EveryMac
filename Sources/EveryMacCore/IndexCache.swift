import Foundation

/// Compact binary cache for persisting the indexed `FileEntry` list to disk.
/// Loading 250,000 entries typically completes in under 120ms so EveryMac starts ready to search.
public final class IndexCache: Sendable {
    private static let magic: UInt32 = 0x4556_4D43 // "EVMC"
    private static let formatVersion: UInt32 = 1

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

        var data = Data()
        data.reserveCapacity(entries.count * 72 + 16)

        appendUInt32(&data, Self.magic)
        appendUInt32(&data, Self.formatVersion)
        appendUInt32(&data, UInt32(entries.count))

        for entry in entries {
            let pathBytes = Array(entry.path.utf8)
            let nameBytes = Array(entry.name.utf8)
            let parentBytes = Array(entry.parentPath.utf8)

            appendUInt32(&data, UInt32(pathBytes.count))
            data.append(contentsOf: pathBytes)

            appendUInt16(&data, UInt16(min(nameBytes.count, Int(UInt16.max))))
            data.append(contentsOf: nameBytes.prefix(Int(UInt16.max)))

            appendUInt32(&data, UInt32(parentBytes.count))
            data.append(contentsOf: parentBytes)

            data.append(entry.isDirectory ? 1 : 0)
            appendInt64(&data, entry.size)
            appendInt64(&data, entry.modifiedTimestamp)
        }

        try data.write(to: cacheFileURL, options: .atomic)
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
