import Foundation
import Testing
@testable import MacPulse

struct DiskScannerTests {
    private let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    private func scanner() -> DiskScannerService {
        let bin = home.appendingPathComponent(".Trash")
        return DiskScannerService(home: home, largeThreshold: 4, installed: { $0 == "org.example.installed" }) { url in
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let destination = bin.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }

    @discardableResult
    private func write(_ path: String, _ contents: String = "data") throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @Test func cacheBucketsAndLeftovers() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        for path in ["Library/Caches/Browser", "Library/Logs/Example", "Library/Caches/pip",
                     "Library/Caches/Homebrew", "Library/Developer/Xcode/DerivedData", ".npm/_cacache",
                     "Library/Application Support/org.example.gone", "Library/Application Support/org.example.installed",
                     "Library/Caches/com.apple.system", "Library/Application Support/MacPulse"] {
            try write(path + "/nested/file")
        }
        try write("Library/Preferences/com.apple.finder.plist")
        try write("Library/Preferences/net.vendor.old.plist")
        try write("Library/Application Support/org.example.database.sqlite")
        try write("Library/Preferences/org.vendor.settings.plist/nested")
        let report = try await scanner().scan()
        #expect(report.rows(.developer).count == 4)
        #expect(report.rows(.caches).count == 2)
        #expect(report.rows(.caches).first { $0.name == "Browser" }?.safety == "Safe to Clean")
        #expect(report.rows(.caches).first { $0.name == "Example" }?.safety == "Review First")
        #expect(report.rows(.leftovers).map(\.name).sorted() == ["net.vendor.old.plist", "org.example.gone"])
        #expect(report.items.allSatisfy { $0.bytes == 4 })
    }

    @Test func contentChecksAndKeeperLock() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Documents/one", "ABCD")
        try write("Downloads/two", "ABCD")
        try write("Downloads/other", "DCBA")
        try write("Downloads/bigger", "123456")
        let service = scanner()
        let report = try await service.scan()
        let sorted = await service.sortedRows(report, category: .large, order: [KeyPathComparator(\.bytes, order: .reverse)])
        #expect(sorted.map(\.bytes) == [6, 4, 4, 4])
        #expect(report.duplicateGroups == 1)
        #expect(report.extraCopies == 1)
        let matches = report.rows(.duplicates)
        #expect(matches.count == 2)
        let keep = try #require(matches.first { $0.keeper })
        let copy = try #require(matches.first { !$0.keeper })
        #expect(sorted.contains { $0.keeper && $0.id == keep.id })
        #expect(try await service.undoLog().isEmpty)
        await #expect(throws: StorageError.unavailable) { try await service.moveToTrash(keep.id) }
        try Data("changed".utf8).write(to: keep.url)
        await #expect(throws: StorageError.changed) { try await service.moveToTrash(copy.id) }
        #expect(try String(contentsOf: copy.url, encoding: .utf8) == "ABCD")
    }

    @Test func skipLinksAndSystemLocations() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let privateFile = try write("Library/Keychains/private")
        try write("Documents/.hidden")
        try write("Documents/Example.app/Contents/MacOS/main")
        try write("Library/Logs/com.apple.demo/file")
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("Downloads"),
                                                   withDestinationURL: privateFile.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("Documents/alias"),
                                                   withDestinationURL: privateFile)
        try FileManager.default.linkItem(at: privateFile, to: home.appendingPathComponent("Documents/link"))
        let service = scanner()
        #expect(try await service.scan().items.isEmpty)
        await #expect(throws: StorageError.unavailable) { try await service.moveToTrash(privateFile.path) }
    }

    @Test func reversibleTrashAndConflict() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Downloads/report", "original")
        let service = scanner()
        let report = try await service.scan()
        let item = try #require(report.items.first)
        try await service.moveToTrash(item.id)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let next = scanner()
        let log = try await next.undoLog()
        let entry = try #require(log.first)
        #expect(try String(contentsOf: entry.trashed, encoding: .utf8) == "original")
        try write("Downloads/report", "replacement")
        await #expect(throws: StorageError.conflict) { try await next.restore(entry.id) }
        try FileManager.default.moveItem(at: file, to: home.appendingPathComponent("replacement"))
        try await next.restore(entry.id)
        #expect(try String(contentsOf: file, encoding: .utf8) == "original")
        #expect(try await next.undoLog().isEmpty)
    }

    @Test func protectedChildrenExcludeTheirEntireCleanupFolder() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/Example/nested/com.apple.private/file")
        try write("Library/Logs/Example/DiagnosticReports/report")
        try write("Library/Caches/Other/file")
        let service = scanner()
        let report = try await service.scan()
        #expect(report.rows(.caches).map(\.name) == ["Other"])
        #expect(report.skipped == 2)
    }

    @Test func protectedChildAddedAfterReviewBlocksTrash() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Library/Caches/Example/nested/file")
        let service = scanner()
        let report = try await service.scan()
        let item = try #require(report.items.first)
        // Renaming a nested file leaves the top-level timestamp and total size unchanged.
        let protected = file.deletingLastPathComponent().appendingPathComponent("com.apple.private")
        try FileManager.default.moveItem(at: file, to: protected)
        await #expect(throws: StorageError.unavailable) { try await service.moveToTrash(item.id) }
        #expect(FileManager.default.fileExists(atPath: protected.path))
        #expect(try await service.undoLog().isEmpty)
    }

    @Test func changedCacheFolderIsNotMoved() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Library/Caches/Example/nested/file")
        let service = scanner()
        let report = try await service.scan()
        let cache = try #require(report.items.first)
        try Data("longer than before".utf8).write(to: file)
        await #expect(throws: StorageError.changed) { try await service.moveToTrash(cache.id) }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func cancelledScanDoesNotPublishTargets() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Library/Caches/Earlier")
        try write("Library/Preferences/org.example.trigger.plist")
        let service = DiskScannerService(home: home, installed: { _ in
            // Cancel after the cache phase has already discovered a candidate.
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        })
        let work = Task { try await service.scan() }
        await #expect(throws: CancellationError.self) { try await work.value }
        await #expect(throws: StorageError.unavailable) { try await service.moveToTrash(file.path) }
    }
}
