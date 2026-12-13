import Foundation
@testable import EveryMacCore

#if canImport(Testing)
import Testing

@Suite("EveryMacCore")
struct EveryMacCoreSwiftTests {
    @Test("FastScanner scans files, skips hidden & ignored dirs, and round-trips IndexCache")
    func testFastScannerAndIndexCacheRoundTrip() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EveryMacTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let subDir = tempRoot.appendingPathComponent("工作文档", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let fileA = tempRoot.appendingPathComponent("测试报告_2026.pdf")
        let fileB = subDir.appendingPathComponent("会议纪要.docx")
        let hiddenFile = tempRoot.appendingPathComponent(".secret_file")
        let ignoredDir = tempRoot.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        let ignoredFile = ignoredDir.appendingPathComponent("index.js")

        try Data("hello world".utf8).write(to: fileA)
        try Data("meeting notes content".utf8).write(to: fileB)
        try Data("hidden".utf8).write(to: hiddenFile)
        try Data("module.exports = {}".utf8).write(to: ignoredFile)

        let config = IndexConfiguration(
            roots: [tempRoot.path],
            excludedDirectoryNames: ["node_modules"],
            excludedPathPrefixes: [],
            includeHiddenFiles: false,
            skipBundleContents: true
        )

        let scanner = FastScanner()
        let result = scanner.scan(configuration: config)

        let names = Set(result.entries.map(\.name))
        #expect(names.contains("测试报告_2026.pdf"))
        #expect(names.contains("工作文档"))
        #expect(names.contains("会议纪要.docx"))
        #expect(!names.contains(".secret_file"))
        #expect(!names.contains("node_modules"))
        #expect(!names.contains("index.js"))

        let pdfEntry = try #require(result.entries.first { $0.name == "测试报告_2026.pdf" })
        #expect(pdfEntry.size == 11)
        #expect(pdfEntry.extensionLower == "pdf")
        #expect(pdfEntry.category == .document)
        #expect(!pdfEntry.isDirectory)

        let dirEntry = try #require(result.entries.first { $0.name == "工作文档" })
        #expect(dirEntry.isDirectory)
        #expect(dirEntry.category == .folder)

        // Verify binary cache round-trip
        let cacheURL = tempRoot.appendingPathComponent("test.index.bin")
        let cache = IndexCache(cacheFileURL: cacheURL)
        try cache.save(entries: result.entries)
        let loaded = try #require(cache.load())
        #expect(loaded.count == result.entries.count)
        #expect(Set(loaded.map(\.path)) == Set(result.entries.map(\.path)))
    }

    @Test("QueryEngine supports multi-term, negation, ext:, wildcard, path:, regex, and categories")
    func testQueryEngineFiltersAndSyntax() {
        let entries: [FileEntry] = [
            FileEntry(path: "/Users/test/Desktop/项目方案_2026.pdf", name: "项目方案_2026.pdf", parentPath: "/Users/test/Desktop", isDirectory: false, size: 1024, modifiedTimestamp: 1700000100),
            FileEntry(path: "/Users/test/Desktop/项目方案_草稿.pdf", name: "项目方案_草稿.pdf", parentPath: "/Users/test/Desktop", isDirectory: false, size: 512, modifiedTimestamp: 1700000050),
            FileEntry(path: "/Users/test/Downloads/vacation_photo.png", name: "vacation_photo.png", parentPath: "/Users/test/Downloads", isDirectory: false, size: 204800, modifiedTimestamp: 1700000200),
            FileEntry(path: "/Users/test/Documents/报表2026.xlsx", name: "报表2026.xlsx", parentPath: "/Users/test/Documents", isDirectory: false, size: 4096, modifiedTimestamp: 1700000150),
            FileEntry(path: "/Users/test/Documents/项目资料", name: "项目资料", parentPath: "/Users/test/Documents", isDirectory: true, size: 0, modifiedTimestamp: 1700000300)
        ]

        let r1 = QueryEngine.search(entries: entries, request: SearchRequest(query: "项目 !草稿"))
        #expect(r1.totalMatches == 2)
        #expect(!r1.items.contains { $0.name.contains("草稿") })

        let r2 = QueryEngine.search(entries: entries, request: SearchRequest(query: "ext:pdf;xlsx"))
        #expect(r2.totalMatches == 3)

        let r3 = QueryEngine.search(entries: entries, request: SearchRequest(query: "*.png"))
        #expect(r3.items.map(\.name) == ["vacation_photo.png"])

        let r4 = QueryEngine.search(entries: entries, request: SearchRequest(query: "path:downloads"))
        #expect(r4.items.map(\.name) == ["vacation_photo.png"])

        let r5 = QueryEngine.search(entries: entries, request: SearchRequest(query: "/2026\\.(pdf|xlsx)$/"))
        #expect(r5.totalMatches == 2)

        let r6 = QueryEngine.search(entries: entries, request: SearchRequest(query: "", category: .folder))
        #expect(r6.items.map(\.name) == ["项目资料"])

        let r7 = QueryEngine.search(entries: entries, request: SearchRequest(query: ""))
        #expect(r7.items.first?.name == "项目资料")
    }
}
#elseif canImport(XCTest)
import XCTest

final class EveryMacCoreXCTests: XCTestCase {
    func testQueryEngineBasic() {
        let entries: [FileEntry] = [
            FileEntry(path: "/Users/test/Desktop/项目方案_2026.pdf", name: "项目方案_2026.pdf", parentPath: "/Users/test/Desktop", isDirectory: false, size: 1024, modifiedTimestamp: 1700000100),
            FileEntry(path: "/Users/test/Desktop/项目方案_草稿.pdf", name: "项目方案_草稿.pdf", parentPath: "/Users/test/Desktop", isDirectory: false, size: 512, modifiedTimestamp: 1700000050)
        ]
        let r1 = QueryEngine.search(entries: entries, request: SearchRequest(query: "项目 !草稿"))
        XCTAssertEqual(r1.totalMatches, 1)
    }
}
#endif
