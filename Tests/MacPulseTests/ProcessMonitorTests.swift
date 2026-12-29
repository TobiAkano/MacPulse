import Foundation
import Testing
@testable import MacPulse

struct ProcessMonitorTests {
    @Test func parsesPSOutput() throws {
        let record = try #require(ProcessRecord(
            "   136  1  501  124.3  32768 Thu Dec  3 20:19:49 2026     /Applications/My App.app/Contents/MacOS/My App"
        ))
        #expect(record.name == "My App")
        #expect(record.path.hasPrefix("/Applications/"))
        #expect(record.parent == 1)
        #expect(record.id.started == "Thu Dec 3 20:19:49 2026")
        #expect(record.rss == 33_554_432)
        #expect(record.cpu == 124.3)
        #expect(ProcessRecord("incomplete") == nil)
    }

    @Test(arguments: ["WindowServer", "Finder", "Dock", "loginwindow", "kernel_task", "coreaudiod"])
    func protectsSystemProcesses(_ name: String) async throws {
        let line = "99 1 501 3.0 1536 Mon Jan 1 10:00:00 2024 /System/Library/\(name)"
        let record = try #require(ProcessRecord(line[...]))
        let snapshot = ProcessSnapshot(processes: [record], apps: [
            99: AppRecord(sampleName: "Localized", path: "/System/Library/Test.app")
        ])
        let service = ProcessMonitorService()
        #expect(snapshot.grouped.count == 1)
        for row in snapshot.raw + snapshot.grouped {
            #expect(row.isProtected)
            #expect(!row.canQuit)
            await #expect(throws: ProcessMonitorService.MonitorError.locked) {
                try await service.requestQuit(row)
            }
        }
    }

    @Test func groupsHelpersExactlyOnce() throws {
        let records = [
            "90 1 501 1.0 10 Mon Jan 1 10:00:00 2024 /Test.app/Contents/MacOS/Test",
            "91 90 501 2.0 20 Mon Jan 1 10:00:00 2024 Helper",
            "92 91 501 3.0 30 Mon Jan 1 10:00:00 2024 Child",
            "93 1 501 4.0 40 Mon Jan 1 10:00:00 2024 /Test.app/Contents/Frameworks/Service",
            "94 90 502 5.0 50 Mon Jan 1 10:00:00 2024 Other",
            "95 90 501 6.0 60 Mon Jan 1 10:00:00 2024 Dock"
        ].compactMap { ProcessRecord($0[...]) }
        let snapshot = ProcessSnapshot(processes: records, apps: [
            90: AppRecord(sampleName: "Test", path: "/Test.app")
        ])
        let group = try #require(snapshot.grouped.first)
        #expect(snapshot.raw.count == 6)
        #expect(group.members.map(\.pid) == [90, 91, 92, 93])
        #expect(group.cpu == 10)
        #expect(group.rss == 102_400)
        #expect(!group.canQuit)
    }

    @Test func numericSortingAndSampleSafety() {
        let rows = ProcessSnapshot.sample.raw
        #expect(rows.allSatisfy { !$0.canQuit })
        #expect(rows.sorted(using: KeyPathComparator(\.cpu)).map(\.pid) == [44, 42, 43])
        #expect(rows.sorted(using: KeyPathComparator(\.rss, order: .reverse)).map(\.pid) == [43, 42, 44])
        #expect(rows.sorted(using: KeyPathComparator(\.pid, order: .reverse)).map(\.pid) == [44, 43, 42])
    }
}
