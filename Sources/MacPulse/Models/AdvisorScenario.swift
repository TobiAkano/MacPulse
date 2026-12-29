import Foundation

enum AdvisorScenario: String, CaseIterable, Sendable {
    case gaming = "Gaming"
    case focus = "Deep Work"
    case battery = "Battery Saver"
    case call = "Video Call"
    case custom = "Custom"

    func profile(for text: String) -> Self {
        guard self == .custom else { return self }
        let goal = text.lowercased()
        if ["call", "meeting", "zoom", "conference"].contains(where: goal.contains) { return .call }
        if ["battery", "power", "energy"].contains(where: goal.contains) { return .battery }
        if ["game", "gaming", "fps"].contains(where: goal.contains) { return .gaming }
        if ["focus", "work", "study", "write"].contains(where: goal.contains) { return .focus }
        return .custom
    }

    var guidance: String {
        switch self {
        case .gaming: "Prioritize CPU and memory for your game."
        case .focus: "Reduce distractions from chat and entertainment apps."
        case .battery: "Reduce sustained CPU use to save power."
        case .call: "Leave browsers and call apps open. Reduce CPU and sync activity."
        case .custom: "Reduce resource use while keeping apps named in your goal open."
        }
    }

    func score(_ row: ProcessRow, custom text: String) -> Double {
        let name = row.name.lowercased()
        let cpu = row.cpu
        let gb = Double(row.rss) / 1_073_741_824
        if self == .custom && text.lowercased().contains(name) { return 0 }
        switch profile(for: text) {
        case .gaming:
            return cpu + 15 * gb
        case .focus:
            let distractions = ["slack", "messages", "mail", "telegram", "whatsapp", "spotify", "music"]
            return distractions.contains(where: name.contains) ? 100 + cpu : cpu * 0.4 + gb
        case .battery:
            return cpu
        case .call:
            let calls = ["zoom", "teams", "facetime", "webex", "meet", "safari", "chrome",
                         "browser", "firefox", "edge", "brave", "arc", "slack"]
            if calls.contains(where: name.contains) { return 0 }
            return cpu + (["dropbox", "onedrive", "sync"].contains(where: name.contains) ? 15 : 0)
        case .custom:
            return cpu + (text.lowercased().contains("memory") || text.lowercased().contains("ram") ? 30 : 6) * gb
        }
    }
}
