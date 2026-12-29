import SwiftUI

struct MiniToolbar: View {
    let monitor: SystemMonitor
    let gaming: GamingModeManager
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("MacPulse").font(.headline)
                Spacer()
                SourceLabel(sample: monitor.isSample)
            }
            Divider()
            LabeledContent("Memory", value: monitor.metrics.memoryPercent)
            LabeledContent("CPU", value: monitor.metrics.cpuPercent)
            LabeledContent("Thermal State", value: monitor.metrics.thermalLabel)
            Divider()
            GamingControls(manager: gaming, sample: monitor.demoMode)
            Divider()
            HStack {
                Button("Open MacPulse") {
                    dismiss()
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.disabled(gaming.busy)
            }
        }
        .monospacedDigit()
        .padding(18)
        .frame(width: 270)
    }
}

struct SourceLabel: View {
    let sample: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(sample ? Color.orange : .green).frame(width: 7, height: 7)
            Text(sample ? "Sample data" : "Live").foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
