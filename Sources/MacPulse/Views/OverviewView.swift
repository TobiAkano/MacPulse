import SwiftUI

struct OverviewView: View {
    let monitor: SystemMonitor
    @State private var result: SystemMetrics?

    var body: some View {
        let metrics = monitor.metrics
        VStack(spacing: 20) {
            HStack {
                Text("System status").font(.title.bold())
                Spacer()
                SourceLabel(sample: monitor.isSample)
            }
            HStack(spacing: 16) {
                MemoryRing(metrics: metrics)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .panel()
                VStack(spacing: 16) {
                    reading("CPU", icon: "cpu", value: metrics.cpuPercent, color: .blue)
                    reading("Thermal State", icon: "thermometer.medium",
                            value: metrics.thermalLabel, color: .orange)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: 260)
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Boost", systemImage: "bolt.fill").font(.headline)
                    Text(result?.recommendation ?? "Check for ways to reduce system load. No apps will be closed.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(result == nil ? "Run check" : "Check again") {
                    result = metrics
                }
                .disabled(metrics.cpu == nil)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(20)
            .panel()
            Spacer(minLength: 0)
        }
        .padding(24)
        .monospacedDigit()
        .onChange(of: monitor.isSample) { result = nil }
    }

    private func reading(_ title: String, icon: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.secondary, color)
            Text(value).font(.largeTitle.weight(.semibold))
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .panel()
    }
}

private struct MemoryRing: View {
    let metrics: SystemMetrics

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 14)
                Circle()
                    .trim(to: metrics.memoryFraction)
                    .stroke(AngularGradient(colors: [.teal, .cyan, .blue], center: .center),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: metrics.memoryFraction)
                VStack(spacing: 4) {
                    Text(metrics.memoryPercent).font(.system(size: 34, weight: .semibold))
                    Text("Memory").foregroundStyle(.secondary)
                }
            }
            .frame(width: 164, height: 164)
            Text(metrics.memoryDetail).font(.headline)
        }
        .accessibilityElement(children: .combine)
        .help("Estimated memory use from active, wired and compressed pages, excluding purgeable pages.")
    }
}

private extension View {
    func panel() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary) }
    }
}
