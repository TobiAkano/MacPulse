import SwiftUI

@main
struct MacPulseApp: App {
    private let monitor = SystemMonitor()

    private let gaming = GamingModeManager()

    init() {
        // Keep sampling when only the menu bar item is visible.
        Task { [monitor] in await monitor.run() }
    }

    var body: some Scene {
        Window("MacPulse", id: "main") {
            MainView(monitor: monitor, gaming: gaming)
                .frame(minWidth: 780, minHeight: 510)
        }
        .defaultSize(width: 920, height: 580)

        MenuBarExtra("MacPulse", systemImage: "waveform.path.ecg") {
            MiniToolbar(monitor: monitor, gaming: gaming)
        }
        .menuBarExtraStyle(.window)
    }
}
