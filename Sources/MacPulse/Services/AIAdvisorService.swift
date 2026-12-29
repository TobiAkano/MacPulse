import AppKit
import Observation

extension ProcessMonitorService {
    nonisolated static func isProtected(_ row: ProcessRow) -> Bool {
        row.isProtected || ProcessProtection.isProtected(row.name)
            || row.members.contains(where: \.isProtected)
            || row.app?.quitTarget.map(ProcessProtection.isProtected) == true
    }

    nonisolated static func eligible(_ row: ProcessRow, allowlist: [String], sample: Bool) -> Bool {
        guard !isProtected(row), let app = row.app, !row.members.isEmpty,
              sample || (row.canQuit && app.quitTarget?.isTerminated == false) else { return false }
        let candidate = GamingApp(id: row.pid, name: app.name, path: app.bundlePath,
                                  bundleID: app.bundleID ?? "", status: .ready)
        return !candidate.shouldKeep(allowlist, executable: row.process.name)
            && !row.members.contains { member in
                allowlist.contains { GamingApp.key($0) == GamingApp.key(member.name) }
            }
    }

    func quitAdvised(_ original: ProcessRow, allowlist: [String]) throws {
        guard Self.eligible(original, allowlist: allowlist, sample: false),
              let fresh = try snapshot().grouped.first(where: { $0.id == original.id }),
              Self.eligible(fresh, allowlist: allowlist, sample: false),
              fresh.app?.quitTarget?.isEqual(original.app?.quitTarget) == true else {
            throw MonitorError.locked
        }
        try requestQuit(fresh)
    }
}

@MainActor @Observable
final class AIAdvisorService {
    private let gaming: GamingModeManager
    private let monitor: SystemMonitor
    private let processes = ProcessMonitorService()
    private var results: [ProcessRow] = []
    private var sampled = false
    private var generation = 0
    private(set) var busy = false
    private(set) var status: String?
    var scenario = AdvisorScenario.gaming { didSet { reset() } }
    var custom = "" { didSet { reset() } }
    var config = AdvisorConfiguration() { didSet { reset() } }

    init(gaming: GamingModeManager, monitor: SystemMonitor) {
        self.gaming = gaming
        self.monitor = monitor
    }

    var sample: Bool { monitor.isSample }
    var goal: String { scenario == .custom ? custom.trimmingCharacters(in: .whitespacesAndNewlines) : scenario.rawValue }
    var recommendations: [ProcessRow] {
        guard sampled == sample else { return [] }
        return results.filter { ProcessMonitorService.eligible($0, allowlist: gaming.allowlist, sample: sample) }
    }

    func reset() {
        generation += 1
        results = []
        status = nil
    }

    nonisolated static func ranked(_ rows: [ProcessRow], scenario: AdvisorScenario, goal: String,
                                   allowlist: [String], sample: Bool) -> [ProcessRow] {
        var scored: [(row: ProcessRow, score: Double)] = []
        for row in rows where ProcessMonitorService.eligible(row, allowlist: allowlist, sample: sample) {
            let score = scenario.score(row, custom: goal)
            if score >= 5 { scored.append((row, score)) }
        }
        scored.sort { a, b in
            if a.score == b.score { return a.row.pid < b.row.pid }
            return a.score > b.score
        }
        return scored.map { $0.row }
    }

    func analyze() async {
        guard !busy, !goal.isEmpty else { return }
        reset()
        let token = generation
        busy = true
        defer { busy = false }
        let demo = sample
        let snapshot = demo ? ProcessSnapshot.sample : try? await processes.snapshot()
        guard token == generation, demo == sample else { return }
        guard let snapshot else {
            status = "App list unavailable. " + monitor.metrics.recommendation
            return
        }
        let options = Self.ranked(snapshot.grouped, scenario: scenario, goal: goal,
                                  allowlist: gaming.allowlist, sample: demo)
        let selection = await StructuredAdvisor.select(demo ? AdvisorConfiguration() : config,
                                                       goal: goal, rows: options)
        guard token == generation, demo == sample else { return }
        sampled = demo
        results = selection.apps
        let source = demo ? "Sample · Offline" : selection.source
        status = source + " · " + (recommendations.isEmpty ? "No eligible apps to suggest." : "Review before quitting.")
        let metrics = monitor.metrics
        if metrics.thermal == .critical || metrics.thermal == .serious
            || metrics.memoryFraction >= 0.85 || (metrics.cpu ?? 0) >= 0.8 {
            status = (status ?? "") + " " + metrics.recommendation
        }
    }

    func keep(_ id: ProcessRecord.ID) {
        guard !busy, !sample, let row = recommendations.first(where: { $0.id == id }) else { return }
        gaming.add(row.name)
    }

    func quit(_ id: ProcessRecord.ID) async {
        guard !busy, !sample, let row = recommendations.first(where: { $0.id == id }) else { return }
        busy = true
        defer { busy = false }
        let token = generation
        let success = await gaming.quitAdvised(row, using: processes)
        guard token == generation else { return }
        results.removeAll { $0.id == id }
        status = success ? "Quit requested." : "App unavailable or locked. Run another check."
    }
}
