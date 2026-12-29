import Foundation

actor StartupManagerService {
    private struct Backup: Codable {
        struct Agent: Codable {
            let label: String
            let enabled: Bool
            let plist: Data
        }
        var logins: [String: LoginEntry] = [:]
        var agents: [String: Agent] = [:]
    }

    private let system: any StartupSystem
    private let agents: URL
    private let backupURL: URL
    private let files = FileManager.default

    init(library: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library"),
         system: any StartupSystem = MacStartupSystem()) {
        self.system = system
        agents = library.appendingPathComponent("LaunchAgents")
        backupURL = library.appendingPathComponent("Application Support/MacPulse/StartupBackups.json")
    }

    private func readBackup() throws -> Backup {
        guard files.fileExists(atPath: backupURL.path) else { return Backup() }
        do {
            return try JSONDecoder().decode(Backup.self, from: Data(contentsOf: backupURL))
        } catch { throw StartupError.backup }
    }

    private func save(_ backup: Backup) throws {
        do {
            let directory = backupURL.deletingLastPathComponent()
            try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  attributes[.ownerAccountID] as? UInt32 == getuid(),
                  let permissions = attributes[.posixPermissions] as? Int,
                  permissions & 0o022 == 0 else { throw StartupError.backup }
            try JSONEncoder().encode(backup).write(to: backupURL, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
        } catch { throw StartupError.backup }
    }

    func scan() -> StartupReport {
        var report = StartupReport()
        let backup = try? readBackup()
        if backup == nil { report.notices.append(StartupError.backup.localizedDescription) }
        do {
            let live = try system.loginItems()
            let groups = Dictionary(grouping: live, by: \.path)
            var entries = live
            if let backup {
                entries += backup.logins.values.filter { groups[$0.path] == nil }
            }
            var seen = Set<String>()
            for entry in entries {
                let matches = groups[entry.path] ?? []
                var item = StartupItem(kind: .login, label: entry.name, executable: entry.path,
                                       plist: nil, enabled: !matches.isEmpty, login: entry)
                guard seen.insert(item.id).inserted else { continue }
                if matches.count > 1 { item.lock = "Duplicate registration" }
                if !entry.path.hasPrefix("/") || !files.fileExists(atPath: entry.path) {
                    item.lock = "Login target unavailable"
                }
                report.items.append(item)
            }
        } catch {
            report.notices.append("Login Items unavailable. Allow MacPulse to control System Events in System Settings › Privacy & Security › Automation, then refresh.")
        }

        do {
            report.items += try scanAgents()
        } catch {
            report.notices.append("Couldn’t inspect ~/Library/LaunchAgents. Check folder permissions.")
        }
        for i in report.items.indices {
            if report.items[i].protected { report.items[i].lock = "Protected system item" }
            if backup == nil { report.items[i].lock = "Backup unavailable" }
        }
        report.items.sort { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        return report
    }

    private func scanAgents() throws -> [StartupItem] {
        guard files.fileExists(atPath: agents.path) else { return [] }
        let attributes = try files.attributesOfItem(atPath: agents.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? UInt32 == getuid() else { throw StartupError.changed }
        let urls = try files.contentsOfDirectory(at: agents, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])
        let states = try? system.overrides()
        let loaded = try? system.loadedLabels()
        var rows = urls.filter { $0.pathExtension == "plist" }.map { url in
            var row = StartupItem(kind: .agent, label: url.lastPathComponent, executable: "",
                                  plist: url, enabled: nil, lock: "Invalid or unsafe plist")
            guard let attrs = try? files.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  attrs[.ownerAccountID] as? UInt32 == getuid(),
                  let mode = attrs[.posixPermissions] as? Int, mode & 0o022 == 0,
                  let size = attrs[.size] as? Int, size <= 1_048_576,
                  let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return row }

            guard let label = plist["Label"] as? String, !label.isEmpty else {
                row.lock = "Missing service label"
                return row
            }
            guard let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first,
                  !program.isEmpty else {
                return StartupItem(kind: .agent, label: label, executable: "", plist: url,
                                   enabled: nil, lock: "Missing executable")
            }

            let disabled = plist["Disabled"] as? Bool ?? false
            row = StartupItem(kind: .agent, label: label, executable: program, plist: url,
                              enabled: states.map { $0[label] ?? !disabled },
                              loaded: loaded?.contains(label), contents: data)
            if states == nil { row.lock = "launchctl status unavailable" }
            if plist["Disabled"] != nil && !(plist["Disabled"] is Bool) {
                row.lock = "Invalid Disabled setting"
            }
            if !label.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) {
                row.lock = "Unsupported service label"
            }
            return row
        }
        let counts = Dictionary(grouping: rows, by: \.label)
        for i in rows.indices where (counts[rows[i].label]?.count ?? 0) > 1 {
            rows[i].lock = "Duplicate service label"
        }
        return rows
    }

    func setEnabled(_ enabled: Bool, for item: StartupItem) throws {
        guard item.lock == nil, let previous = item.enabled, previous != enabled,
              scan().items.contains(item) else { throw StartupError.changed }
        var backup = try readBackup()
        switch item.kind {
        case .agent:
            guard let url = item.plist, let data = item.contents else { throw StartupError.changed }
            backup.agents[url.path] = Backup.Agent(label: item.label, enabled: previous, plist: data)
            try save(backup)
            // Only change launchd's persistent override. Leave the file and live job intact.
            try system.setAgent(item.label, enabled: enabled)
            guard try scanAgents().contains(where: {
                $0.id == item.id && $0.contents == data && $0.enabled == enabled
            }) else { throw StartupError.verification }
        case .login:
            guard let entry = item.login else { throw StartupError.changed }
            if !enabled {
                backup.logins[entry.path] = entry
                try save(backup)
            }
            try system.setLogin(entry, enabled: enabled)
            let matches = try system.loginItems().filter { $0.path == entry.path }
            guard enabled ? (matches.count == 1 && matches.first?.hidden == entry.hidden) : matches.isEmpty
            else { throw StartupError.verification }
            if enabled {
                backup.logins.removeValue(forKey: entry.path)
                try save(backup)
            }
        }
    }
}
