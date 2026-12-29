import Foundation

protocol StartupSystem: Sendable {
    func loginItems() throws -> [LoginEntry]
    func setLogin(_ entry: LoginEntry, enabled: Bool) throws
    func overrides() throws -> [String: Bool]
    func loadedLabels() throws -> Set<String>
    func setAgent(_ label: String, enabled: Bool) throws
}

struct MacStartupSystem: StartupSystem {
    private var domain: String { "gui/\(getuid())" }

    private func run(_ executable: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw StartupError.command }
        return data
    }

    // Pass paths as arguments, never as executable script text.
    private static let script = """
    function run(args) {
        const events = Application("System Events");
        const items = events.loginItems();
        const entries = items.map(function(item) {
            return {name: item.name(), path: item.path() || "", hidden: item.hidden()};
        });
        if (!args.length) return JSON.stringify(entries);
        const target = JSON.parse(args[1]);
        const matches = entries.filter(function(item) { return item.path === target.path; });
        if (args[0] === "enable" && matches.length === 0) {
            events.loginItems.push(events.LoginItem({path: target.path, hidden: target.hidden}));
        } else if (args[0] === "disable" && matches.length === 1) {
            const item = items[entries.indexOf(matches[0])];
            if (item.path() !== target.path || item.name() !== target.name || item.hidden() !== target.hidden)
                throw Error("Changed login item");
            events.delete(item);
        } else throw Error("Unexpected login item state");
    }
    """

    private func loginCommand(_ arguments: [String]) throws -> Data {
        try run("/usr/bin/osascript", ["-l", "JavaScript", "-e", Self.script] + arguments)
    }

    func loginItems() throws -> [LoginEntry] {
        try JSONDecoder().decode([LoginEntry].self, from: loginCommand([]))
    }

    func setLogin(_ entry: LoginEntry, enabled: Bool) throws {
        let encoded = try JSONEncoder().encode(entry)
        _ = try loginCommand([enabled ? "enable" : "disable", String(decoding: encoded, as: UTF8.self)])
    }

    func overrides() throws -> [String: Bool] {
        let data = try run("/bin/launchctl", ["print-disabled", domain])
        return try Self.parseOverrides(String(decoding: data, as: UTF8.self))
    }

    static func parseOverrides(_ output: String) throws -> [String: Bool] {
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "disabled services = {", lines.last == "}" else { throw StartupError.command }
        var result: [String: Bool] = [:]
        for line in lines.dropFirst().dropLast() where !line.isEmpty {
            let fields = line.components(separatedBy: " => ")
            guard fields.count == 2, fields[0].first == "\"", fields[0].last == "\"" else {
                throw StartupError.command
            }
            let label = String(fields[0].dropFirst().dropLast())
            switch fields[1] {
            case "disabled", "true": result[label] = false
            case "enabled", "false": result[label] = true
            default: throw StartupError.command
            }
        }
        return result
    }

    func loadedLabels() throws -> Set<String> {
        let data = try run("/bin/launchctl", ["list"])
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").dropFirst().compactMap {
            let columns = $0.split(separator: "\t", maxSplits: 2)
            return columns.count == 3 ? String(columns[2]) : nil
        })
    }

    func setAgent(_ label: String, enabled: Bool) throws {
        _ = try run("/bin/launchctl", [enabled ? "enable" : "disable", domain + "/" + label])
    }
}
