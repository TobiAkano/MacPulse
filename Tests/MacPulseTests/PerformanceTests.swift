import Foundation
import Testing
@testable import MacPulse

struct PerformanceTests {
    @Test func historyBoundsByTimeAndCount() throws {
        var history = PerformanceHistory()
        for i in 0...36_000 {
            history.append(.demo(at: Double(i) * 2))
        }
        #expect(history.points.count == 31)
        let first = try #require(history.points.first)
        let last = try #require(history.points.last)
        #expect(last.time - first.time == 60)
        history.append(.demo(at: last.time + 61))
        #expect(history.points.count == 1)
        for i in 1...100 {
            history.append(.demo(at: last.time + 61 + Double(i) / 10))
        }
        #expect(history.points.count == 31)
        history.append(.demo(at: 0))
        #expect(history.points.count == 1)
    }

    @Test func splitCPUAcrossWrap() throws {
        let old = CPUTicks(user: UInt32.max - 1, system: 10, idle: 2, nice: 1)
        let now = CPUTicks(user: 1, system: 12, idle: 6, nice: 2)
        let usage = try #require(now.usage(since: old))
        #expect(usage.user == 0.4)
        #expect(usage.system == 0.2)
        #expect(now.usage(since: now) == nil)
    }

    @Test func ratesExcludeDeviceChurnAndResets() throws {
        let start = TransferSample(time: 1, devices: [
            1: ByteCounters(incoming: 100, outgoing: 200),
            2: ByteCounters(incoming: 90, outgoing: 90),
            3: ByteCounters(incoming: 900, outgoing: 300)
        ])
        let end = TransferSample(time: 3.5, devices: [
            1: ByteCounters(incoming: 150, outgoing: 300),
            2: ByteCounters(incoming: 5, outgoing: 10),
            4: ByteCounters(incoming: 100_000, outgoing: 500_000)
        ])
        let rates = try #require(end.rate(since: start))
        #expect(rates.incoming == 20)
        #expect(rates.outgoing == 40)
        #expect(start.rate(since: start) == nil)
        #expect(TransferSample(time: 65, devices: end.devices).rate(since: start) == nil)
        #expect(TransferSample(time: 2, devices: [:]).rate(since: start) == nil)
    }

    @Test @MainActor func sampleModeResetsHistory() async {
        let monitor = SystemMonitor()
        monitor.demoMode = true
        let task = Task { await monitor.run() }
        defer { task.cancel() }
        for _ in 0..<100 where monitor.history.points.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(monitor.history.points.count == 1)
        #expect(monitor.isSample)
        #expect(monitor.metrics.usage != nil)
        monitor.demoMode = false
        #expect(monitor.history.points.isEmpty)
    }
}
