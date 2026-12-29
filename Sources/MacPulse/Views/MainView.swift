import SwiftUI

private enum SectionID: String, CaseIterable, Identifiable {
    case overview = "Overview / Boost"
    case processes = "Processes"
    case performance = "Performance"
    case storage = "Storage"
    case startup = "Startup & Agents"
    case gaming = "Gaming Mode"
    case settings = "Settings"

    var id: Self { self }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .processes: "list.bullet.rectangle"
        case .performance: "chart.xyaxis.line"
        case .storage: "internaldrive"
        case .startup: "power"
        case .gaming: "gamecontroller"
        case .settings: "gearshape"
        }
    }
}

struct MainView: View {
    @Bindable var monitor: SystemMonitor
    let gaming: GamingModeManager
    let advisor: AIAdvisorService
    @State private var storage = StorageController()
    @AppStorage("startInMenuBar") private var startInMenuBar = false
    @State private var selection: SectionID? = CommandLine.arguments.contains("--performance") ? .performance : .overview

    var body: some View {
        NavigationSplitView {
            List(SectionID.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.icon)
                    .padding(.vertical, 4)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 185, ideal: 205)
            .navigationTitle("MacPulse")
        } detail: {
            let page = selection ?? .overview
            Group {
                switch page {
                case .overview:
                    OverviewView(monitor: monitor, advisor: advisor)
                case .processes:
                    ProcessesView(sample: monitor.demoMode, advisor: advisor)
                case .performance:
                    PerformanceView(monitor: monitor)
                case .storage:
                    StorageView(model: storage, sample: monitor.demoMode)
                case .startup:
                    StartupAgentsView(sample: monitor.demoMode)
                case .gaming:
                    GamingModeView(manager: gaming, sample: monitor.demoMode)
                case .settings:
                    Form {
                        if #available(macOS 15, *) {
                            Toggle("Start in the menu bar", isOn: $startInMenuBar)
                        }
                        Toggle("Use sample data", isOn: $monitor.demoMode)
                            .disabled(gaming.busy || gaming.review != nil || gaming.session != nil)
                        AdvisorSettings(advisor: advisor)
                    }
                    .formStyle(.grouped)
                }
            }
            .navigationTitle(page.rawValue)
            .onChange(of: monitor.isSample) { advisor.reset() }
        }
    }
}
