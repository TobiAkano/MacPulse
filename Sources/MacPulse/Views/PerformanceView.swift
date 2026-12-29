import Charts
import SwiftUI

struct PerformanceView: View {
    let monitor: SystemMonitor

    var body: some View {
        let samples = monitor.history.points
        let latest = monitor.metrics
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Text("Last 60 seconds").font(.headline)
                    Spacer()
                    SourceLabel(sample: monitor.isSample)
                }
                HStack(spacing: 12) {
                    SparkCard("CPU", "cpu", samples, ceiling: 1, lines: [
                        Trace("User", .blue, .percent) { $0.usage?.user },
                        Trace("System", .orange, .percent) { $0.usage?.system }
                    ])
                    SparkCard("Memory", "memorychip", samples, lines: [
                        Trace("Active", .blue, .bytes) { Double($0.memory.active) },
                        Trace("Wired", .purple, .bytes) { Double($0.memory.wired) },
                        Trace("Compressed", .teal, .bytes) { Double($0.memory.compressed) },
                        Trace("Swap used", .orange, .bytes) { $0.memory.swap.map(Double.init) }
                    ])
                }
                HStack(spacing: 12) {
                    SparkCard("Disk I/O", "internaldrive", samples, lines: [
                        Trace("Read", .blue, .rate) { $0.disk?.incoming },
                        Trace("Write", .purple, .rate) { $0.disk?.outgoing }
                    ])
                    SparkCard("Network", "network", samples, lines: [
                        Trace("Down", .teal, .rate) { $0.network?.incoming },
                        Trace("Up", .orange, .rate) { $0.network?.outgoing }
                    ])
                }
                HStack(spacing: 12) {
                    SparkCard("Thermal state", "thermometer.medium", samples, ceiling: 3,
                              caption: latest.thermalLabel, lines: [
                        Trace("Thermal", .orange, .state) { Double($0.thermal.rawValue) }
                    ])
                    .help("From low to high: Nominal, Fair, Serious, Critical")
                    SparkCard("Power", "bolt.fill", samples, ceiling: 1,
                              caption: latest.power.label, lines: [
                        Trace("Battery", .teal, .percent) { $0.power.charge }
                    ])
                }
                Text("Two-second samples. A dash indicates an unavailable reading or a rate waiting for its first interval.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .monospacedDigit()
            .padding(16)
        }
    }
}

private struct Trace: Identifiable {
    enum Unit { case percent, bytes, rate, state }
    let id: String
    let color: Color
    let unit: Unit
    let value: (SystemMetrics) -> Double?

    init(_ name: String, _ color: Color, _ unit: Unit, value: @escaping (SystemMetrics) -> Double?) {
        id = name
        self.color = color
        self.unit = unit
        self.value = value
    }

    func label(_ sample: SystemMetrics?) -> String {
        guard let number = sample.flatMap(value) else { return "—" }
        switch unit {
        case .state: return sample?.thermalLabel ?? "—"
        case .percent: return number.formatted(.percent.precision(.fractionLength(1)))
        case .bytes, .rate:
            let base = unit == .rate ? 1000.0 : 1024.0
            var scaled = number
            var i = 0
            while scaled >= base && i < 4 { scaled /= base; i += 1 }
            let suffix = ["B", "KB", "MB", "GB", "TB"][i] + (unit == .rate ? "/s" : "")
            return String(format: "%.1f %@", scaled, suffix)
        }
    }
}

private struct SparkCard: View {
    struct Point {
        let time: Double
        let value: Double
    }

    let title: String
    let symbol: String
    let samples: [SystemMetrics]
    let ceiling: Double?
    let caption: String?
    let lines: [Trace]

    init(_ title: String, _ symbol: String, _ samples: [SystemMetrics], ceiling: Double? = nil,
         caption: String? = nil, lines: [Trace]) {
        self.title = title
        self.symbol = symbol
        self.samples = samples
        self.ceiling = ceiling
        self.caption = caption
        self.lines = lines
    }

    private func points(for trace: Trace) -> [Point] {
        let now = samples.last?.time ?? 0
        return samples.compactMap { reading in
            trace.value(reading).map { Point(time: reading.time - now, value: $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.headline)
            Group {
                if #available(macOS 15, *) {
                    vectorChart
                } else {
                    markChart
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartXScale(domain: -PerformanceHistory.window...0)
            .chartYScale(domain: 0...(ceiling ?? maximum))
            .frame(height: 52)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))

            if let caption {
                Text(caption).font(.callout.weight(.medium))
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(0..<(lines.count / 2), id: \.self) { index in
                        GridRow {
                            legend(lines[index * 2])
                            legend(lines[index * 2 + 1])
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
    }

    private func legend(_ trace: Trace) -> some View {
        HStack(spacing: 4) {
            Circle().fill(trace.color).frame(width: 6, height: 6)
            Text(trace.id).foregroundStyle(.secondary)
            Text(trace.label(samples.last))
        }
        .font(.caption).lineLimit(1).minimumScaleFactor(0.8)
    }

    @available(macOS 15, *)
    private var vectorChart: some View {
        Chart(lines) { trace in
            LinePlot(points(for: trace), x: .value("Seconds", \.time), y: .value(trace.id, \.value))
                .foregroundStyle(trace.color)
                .interpolationMethod(trace.unit == .state ? .stepEnd : .linear)
        }
    }

    private var markChart: some View {
        Chart(lines) { trace in
            ForEach(points(for: trace), id: \.time) { point in
                LineMark(x: .value("Seconds", point.time), y: .value(trace.id, point.value),
                         series: .value("Metric", trace.id))
                    .foregroundStyle(trace.color)
                    .interpolationMethod(trace.unit == .state ? .stepEnd : .linear)
            }
        }
    }

    private var maximum: Double {
        lines.reduce(1.0) { max($0, samples.compactMap($1.value).max() ?? 0) }
    }
}
