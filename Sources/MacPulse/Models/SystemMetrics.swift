import Foundation

struct SystemMetrics: Sendable {
    let time: Double
    let usedBytes: UInt64
    let totalBytes: UInt64
    let usage: CPUUsage?
    let memory: MemoryUsage
    let power: PowerStatus
    let disk, network: TransferRate?
    var cpu: Double? { usage.map { $0.user + $0.system } }
    let thermal: ProcessInfo.ThermalState
    var memoryFraction: Double { Double(usedBytes) / Double(totalBytes) }
    var memoryPercent: String { Self.percent(memoryFraction) }
    var cpuPercent: String { cpu.map(Self.percent) ?? "—" }
    var memoryDetail: String {
        let used = Double(usedBytes) / 1_073_741_824
        let total = Double(totalBytes) / 1_073_741_824
        return String(format: "%.1f of %.0f GB", used, total)
    }

    private static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    var thermalLabel: String {
        switch thermal {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }

    var recommendation: String {
        if thermal == .serious || thermal == .critical {
            return "Pause intensive tasks and give your Mac time to cool down."
        }
        if (cpu ?? 0) >= 0.8 {
            return "CPU use is high. Check the CPU tab in Activity Monitor for busy apps."
        }
        if memoryFraction >= 0.85 {
            return "Memory use is high. Check memory pressure in Activity Monitor before closing unused apps."
        }
        return "No action suggested based on current CPU, memory and temperature readings."
    }

    static let sample = demo(at: 0)

    static func demo(at time: Double) -> Self {
        let wave = sin(time / 5)
        let active = UInt64(6_200_000_000 + wave * 500_000_000)
        return Self(time: time, usedBytes: active + 4_000_000_000, totalBytes: 16 << 30,
                    usage: CPUUsage(user: 0.17 + wave * 0.1, system: 0.07 + sin(time / 3) * 0.04),
                    memory: MemoryUsage(active: active, wired: 2_800_000_000,
                                        compressed: 1_200_000_000, swap: 250_000_000),
                    power: PowerStatus(source: "Battery", charge: 0.76, charging: false),
                    disk: TransferRate(incoming: 2e6 + 1e6 * wave, outgoing: 4e5 + 2e5 * sin(time)),
                    network: TransferRate(incoming: 5e5 + 3e5 * sin(time / 2), outgoing: 2e5 + wave * 1e5),
                    thermal: .nominal)
    }
}
