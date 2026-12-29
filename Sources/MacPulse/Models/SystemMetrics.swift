import Foundation

struct SystemMetrics {
    let usedBytes: UInt64
    let totalBytes: UInt64
    let cpu: Double?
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

    static let sample = SystemMetrics(usedBytes: 10_200_000_000, totalBytes: 16 << 30,
                                      cpu: 0.24, thermal: .nominal)
}
