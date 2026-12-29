import Foundation

struct LoginEntry: Codable, Equatable, Sendable {
    let name: String
    let path: String
    let hidden: Bool
}

struct StartupItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case login = "Login Items", agent = "LaunchAgents" }

    let kind: Kind
    let label: String
    let executable: String
    let plist: URL?
    let enabled: Bool?
    var loaded: Bool?
    var lock: String?
    var login: LoginEntry?
    var contents: Data?

    var id: String { plist?.path ?? "login:\(executable):\(label)" }
    var status: String {
        let state = enabled.map { $0 ? "Enabled" : "Disabled" } ?? "Unknown"
        guard let loaded else { return state }
        return state + (loaded ? " · Loaded" : " · Not loaded")
    }

    var protected: Bool {
        let names = [label, (executable as NSString).lastPathComponent,
                     URL(fileURLWithPath: executable).deletingPathExtension().lastPathComponent]
        return label.lowercased().hasPrefix("com.apple.") || names.contains(where: ProcessProtection.isProtected)
    }
}

struct StartupReport: Sendable {
    var items: [StartupItem] = []
    var notices: [String] = []
}

enum StartupError: LocalizedError {
    case changed, command, verification, backup

    var errorDescription: String? {
        switch self {
        case .changed: "The item changed or is read-only. Review the refreshed list."
        case .command: "macOS declined the change. Check permissions and try again."
        case .verification: "Couldn’t verify the new status. The backup was retained."
        case .backup: "Can’t access the startup backup. Check permissions in Application Support/MacPulse."
        }
    }
}
