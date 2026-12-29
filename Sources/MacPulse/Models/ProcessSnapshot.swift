import AppKit

struct ProcessRecord: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let pid: pid_t
        let started: String
    }

    let id: ID
    let parent: pid_t
    let uid: uid_t
    let cpu: Double
    let rss: Int64
    let path: String

    var pid: pid_t { id.pid }
    var name: String { (path as NSString).lastPathComponent }
    var isProtected: Bool {
        pid <= 1 || ProcessProtection.isProtected(name)
    }

    // ps emits five fields for lstart in the C locale. Preserve spaces in comm.
    init?(_ line: Substring) {
        let fields = line.split(maxSplits: 10, whereSeparator: \.isWhitespace)
        guard fields.count == 11, let pid = pid_t(fields[0]), pid >= 0,
              let parent = pid_t(fields[1]), let uid = uid_t(fields[2]),
              let cpu = Double(fields[3]), cpu.isFinite, cpu >= 0,
              let kb = Int64(fields[4]), kb >= 0, kb <= Int64.max / 1024 else { return nil }
        id = ID(pid: pid, started: fields[5...9].joined(separator: " "))
        self.parent = parent
        self.uid = uid
        self.cpu = cpu
        rss = kb * 1024
        path = fields[10].trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }
    }
}

enum ProcessProtection {
    private static let names: Set<String> = [
        "windowserver", "finder", "dock", "loginwindow", "kernel_task", "coreaudiod"
    ]

    static func isProtected(_ name: String) -> Bool {
        names.contains(name.lowercased())
    }

    static func isProtected(_ app: NSRunningApplication) -> Bool {
        let identifier = app.bundleIdentifier?.lowercased() ?? ""
        return isProtected(app.localizedName ?? "")
            || isProtected(app.executableURL?.lastPathComponent ?? "")
            || names.contains { identifier == "com.apple." + $0 }
    }
}

struct AppRecord: Sendable {
    let name: String
    let bundlePath: String
    let bundleID: String?
    let quitTarget: NSRunningApplication?
    let executablePath: String?
    let isProtected: Bool

    init(_ app: NSRunningApplication, path: String) {
        name = app.localizedName ?? (path as NSString).lastPathComponent
        bundlePath = path
        bundleID = app.bundleIdentifier
        executablePath = app.executableURL?.path
        quitTarget = app.activationPolicy == .regular ? app : nil
        isProtected = ProcessProtection.isProtected(app)
    }

    init(sampleName: String, path: String) {
        name = sampleName
        bundlePath = path
        bundleID = nil
        executablePath = nil
        quitTarget = nil
        isProtected = ProcessProtection.isProtected(sampleName)
    }
}

struct ProcessRow: Identifiable, Sendable {
    let process: ProcessRecord
    let app: AppRecord?
    let members: [ProcessRecord]
    let name: String
    let cpu: Double
    let rss: Int64
    var id: ProcessRecord.ID { process.id }
    var pid: pid_t { process.pid }
    var isProtected: Bool { process.isProtected || app?.isProtected == true }
    var canQuit: Bool {
        !isProtected && pid != getpid() && process.uid == getuid()
            && app?.quitTarget != nil && app?.executablePath == process.path
    }

    init(_ process: ProcessRecord, app: AppRecord?, members: [ProcessRecord] = []) {
        self.process = process
        self.app = app
        self.members = members
        name = members.isEmpty ? process.name : app?.name ?? process.name
        cpu = members.isEmpty ? process.cpu : members.reduce(0) { $0 + $1.cpu }
        rss = members.isEmpty ? process.rss : members.reduce(0) { $0 + $1.rss }
    }
}

struct ProcessSnapshot: Sendable {
    let raw: [ProcessRow]
    let grouped: [ProcessRow]

    init(processes: [ProcessRecord], apps: [pid_t: AppRecord]) {
        raw = processes.map { ProcessRow($0, app: apps[$0.pid]) }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let roots = apps.filter { byPID[$0.key] != nil }
        // A reparented helper can still be identified by its enclosing bundle.
        let bundles = Dictionary(grouping: roots, by: { $0.value.bundlePath })

        func owner(of process: ProcessRecord) -> pid_t? {
            if roots[process.pid] != nil { return process.pid }
            guard !process.isProtected else { return nil }
            var parent = process.parent
            var visited = Set<pid_t>()
            while parent > 1, visited.insert(parent).inserted, let ancestor = byPID[parent],
                  ancestor.uid == process.uid {
                if roots[parent] != nil { return parent }
                parent = ancestor.parent
            }
            if let end = process.path.range(of: ".app/")?.upperBound,
               let candidates = bundles[String(process.path[..<end].dropLast())],
               candidates.count == 1, let pid = candidates.first?.key, byPID[pid]?.uid == process.uid {
                return pid
            }
            return nil
        }

        var groups: [pid_t: [ProcessRecord]] = [:]
        for process in processes {
            if let pid = owner(of: process) { groups[pid, default: []].append(process) }
        }
        grouped = processes.compactMap { process in
            guard let members = groups[process.pid] else { return nil }
            return ProcessRow(process, app: roots[process.pid], members: members)
        }
    }

    static let sample = ProcessSnapshot(processes: [
        "42 1 501 8.4 262144 Mon Jan 1 10:00:00 2024 /Applications/Browser.app/Contents/MacOS/Browser",
        "43 42 501 14.6 524288 Mon Jan 1 10:01:00 2024 Browser Helper",
        "44 1 501 1.0 98304 Mon Jan 1 10:02:00 2024 /System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"
    ].compactMap { ProcessRecord($0[...]) }, apps: [
        42: AppRecord(sampleName: "Browser", path: "/Applications/Browser.app"),
        44: AppRecord(sampleName: "Finder", path: "/System/Library/CoreServices/Finder.app")
    ])
}
