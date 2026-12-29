import SwiftUI

@main
enum MacPulseApp {
    @MainActor static func main() {
        if #available(macOS 15, *), UserDefaults.standard.bool(forKey: "startInMenuBar") {
            MenuBarLaunch.main()
        } else {
            WindowLaunch.main()
        }
    }
}

// SceneBuilder on macOS 14 cannot conditionally apply the macOS 15 launch modifier.
private struct WindowLaunch: App {
    private let scenes = AppScenes()
    var body: some Scene {
        scenes.mainWindow
        scenes.menuBar
    }
}

@available(macOS 15, *)
private struct MenuBarLaunch: App {
    private let scenes = AppScenes()
    var body: some Scene {
        scenes.mainWindow.defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
        scenes.menuBar
    }
}

@MainActor
private struct AppScenes {
    private let monitor = SystemMonitor()

    private let gaming = GamingModeManager()

    private let advisor: AIAdvisorService

    init() {
        advisor = AIAdvisorService(gaming: gaming, monitor: monitor)
        // Keep sampling when only the menu bar item is visible.
        Task { [monitor] in await monitor.run() }
    }

    var mainWindow: some Scene {
        Window("MacPulse", id: "main") {
            MainView(monitor: monitor, gaming: gaming, advisor: advisor)
                .frame(minWidth: 780, minHeight: 510)
        }
        .defaultSize(width: 920, height: 580)
    }

    var menuBar: some Scene {
        MenuBarExtra("MacPulse", systemImage: "waveform.path.ecg") {
            MiniToolbar(monitor: monitor, gaming: gaming)
        }
        .menuBarExtraStyle(.window)
    }
}
