import SwiftUI

private enum SectionID: String, CaseIterable, Identifiable {
    case overview = "Overview / Boost"
    case processes = "Processes"
    case performance = "Performance"
    case startup = "Startup & Agents"
    case gaming = "Gaming Mode"
    case settings = "Settings"

    var id: Self { self }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .processes: "list.bullet.rectangle"
        case .performance: "chart.xyaxis.line"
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
    @State private var selection: SectionID? = .overview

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
                case .startup:
                    StartupAgentsView(sample: monitor.demoMode)
                case .gaming:
                    GamingModeView(manager: gaming, sample: monitor.demoMode)
                case .settings:
                    Form {
                        Toggle("Use sample data", isOn: $monitor.demoMode)
                            .disabled(gaming.busy || gaming.review != nil || gaming.session != nil)
                        AdvisorSettings(advisor: advisor)
                    }
                    .formStyle(.grouped)
                default:
                    ContentUnavailableView(page.rawValue, systemImage: page.icon,
                        description: Text("This section is planned for a future release."))
                }
            }
            .navigationTitle(page.rawValue)
            .onChange(of: monitor.isSample) { advisor.reset() }
        }
    }
}
