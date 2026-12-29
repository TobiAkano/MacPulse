import Foundation

struct CPUUsage: Sendable {
    let user: Double
    let system: Double
}

struct CPUTicks: Sendable {
    let user, system, idle, nice: UInt32

    func usage(since old: Self) -> CPUUsage? {
        // Kernel counters wrap independently. Nice time is user-space work.
        let userTime = Double(user &- old.user) + Double(nice &- old.nice)
        let systemTime = Double(system &- old.system)
        let total = userTime + systemTime + Double(idle &- old.idle)
        guard total > 0 else { return nil }
        return CPUUsage(user: userTime / total, system: systemTime / total)
    }
}

struct MemoryUsage: Sendable {
    let active, wired, compressed: UInt64
    let swap: UInt64?
}

struct PowerStatus: Sendable {
    let source: String
    let charge: Double?
    let charging: Bool

    var label: String {
        guard let charge else { return source }
        return source + (charging ? " · Charging " : " · ") + charge.formatted(.percent.precision(.fractionLength(0)))
    }
}

struct TransferRate: Sendable {
    let incoming, outgoing: Double
}

struct ByteCounters: Sendable {
    let incoming, outgoing: UInt64
}

struct TransferSample: Sendable {
    let time: Double
    let devices: [UInt64: ByteCounters]

    func rate(since previous: Self) -> TransferRate? {
        let elapsed = time - previous.time
        guard elapsed > 0, elapsed <= 60 else { return nil }
        var incoming = 0.0
        var outgoing = 0.0
        var matched = false
        for (id, now) in devices {
            guard let old = previous.devices[id], now.incoming >= old.incoming,
                  now.outgoing >= old.outgoing else { continue }
            matched = true
            incoming += Double(now.incoming - old.incoming)
            outgoing += Double(now.outgoing - old.outgoing)
        }
        guard matched else { return nil }
        return TransferRate(incoming: incoming / elapsed, outgoing: outgoing / elapsed)
    }
}

struct PerformanceHistory {
    private(set) var points: [SystemMetrics] = []
    static let window = 60.0
    static let capacity = 31

    mutating func append(_ point: SystemMetrics) {
        if let last = points.last, point.time <= last.time { points.removeAll(keepingCapacity: true) }
        points.removeAll { point.time - $0.time > Self.window }
        if points.count >= Self.capacity { points.removeFirst() }
        points.append(point)
    }
}
