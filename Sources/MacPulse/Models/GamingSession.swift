import Foundation

struct GamingApp: Codable, Identifiable, Sendable {
    enum Status: String, Codable {
        case protected = "Protected"
        case kept = "Kept open"
        case ready = "Will request quit"
        case requested = "Quit requested"
        case skipped = "Skipped"
        case closed = "Closed"
        case running = "Open after timeout"
        case restored = "Restored"
        case failed = "Restore failed"

        var restorable: Bool {
            switch self {
            case .requested, .running, .closed, .failed: true
            default: false
            }
        }
    }

    let id: pid_t
    let name: String
    let path: String
    let bundleID: String
    var status: Status

    static let defaults = [
        "Discord", "Steam", "GeForce NOW", "Logi Options+", "Logi Options Plus", "Logitech Options",
        "Logitech G HUB", "G HUB", "LGHUB", "Razer Synapse", "SteelSeries GG", "iCUE",
        "BetterMouse", "SteerMouse", "Mac Mouse Fix", "LinearMouse", "USB Overdrive"
    ]

    static func key(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "." }
    }

    func shouldKeep(_ allowlist: [String], executable: String) -> Bool {
        let filename = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let names = [name, filename, executable, bundleID].map(Self.key)
        return allowlist.contains { names.contains(Self.key($0)) }
    }
}

struct GamingSession: Codable, Sendable {
    let date: Date
    var apps: [GamingApp]
    var active = true

    var pending: [GamingApp] { apps.filter { $0.status.restorable } }
}

struct GamingTarget: Sendable {
    var app: GamingApp
    let row: ProcessRow?
}
