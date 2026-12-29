import AppKit
import Observation

protocol GamingService: Actor {
    func targets() throws -> [GamingTarget]
    func quit(_ target: GamingTarget) throws
    func terminated(_ target: GamingTarget) -> Bool
    func restore(_ app: GamingApp) async throws
}

extension ProcessMonitorService: GamingService {
    func targets() throws -> [GamingTarget] {
        try snapshot().grouped.compactMap { row -> GamingTarget? in
            guard let record = row.app else { return nil }
            let eligible = row.canQuit && !(record.bundleID ?? "").isEmpty
            let app = GamingApp(id: row.pid, name: row.name, path: record.bundlePath,
                                bundleID: record.bundleID ?? "",
                                status: row.isProtected ? .protected : eligible ? .ready : .kept)
            return GamingTarget(app: app, row: row)
        }.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }

    func quit(_ target: GamingTarget) throws {
        guard let row = target.row, target.app.status == .ready,
              row.app?.quitTarget?.bundleURL?.path == target.app.path,
              row.app?.quitTarget?.bundleIdentifier == target.app.bundleID else { throw MonitorError.locked }
        try requestQuit(row)
    }

    func terminated(_ target: GamingTarget) -> Bool {
        target.row?.app?.quitTarget?.isTerminated == true
    }

    func restore(_ app: GamingApp) async throws {
        guard app.status.restorable, !app.bundleID.isEmpty else { throw MonitorError.locked }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty { return }
        let url = URL(fileURLWithPath: app.path)
        guard url.pathExtension == "app", Bundle(url: url)?.bundleIdentifier == app.bundleID else {
            throw MonitorError.unavailable
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}

@MainActor @Observable
final class GamingModeManager {
    private let service: any GamingService
    private let store: UserDefaults
    private let gracePeriod: Duration
    private(set) var allowlist: [String] {
        didSet { store.set(allowlist, forKey: "gaming.allowlist") }
    }
    private(set) var session: GamingSession? {
        didSet {
            if let session {
                store.set(try? JSONEncoder().encode(session), forKey: "gaming.session")
            } else {
                store.removeObject(forKey: "gaming.session")
            }
        }
    }
    private(set) var review: [GamingTarget]?
    private(set) var busy = false
    private(set) var message: String?

    init(service: any GamingService = ProcessMonitorService(), store: UserDefaults = .standard,
         gracePeriod: Duration = .seconds(5)) {
        self.service = service
        self.store = store
        self.gracePeriod = gracePeriod
        allowlist = store.stringArray(forKey: "gaming.allowlist") ?? GamingApp.defaults
        if let data = store.data(forKey: "gaming.session") {
            session = try? JSONDecoder().decode(GamingSession.self, from: data)
        }
    }

    var candidates: [GamingApp] {
        review?.map(\.app).filter { $0.status == .ready } ?? []
    }

    func add(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !GamingApp.key(value).isEmpty,
              !allowlist.contains(where: { GamingApp.key($0) == GamingApp.key(value) }) else { return }
        allowlist.append(value)
        review = nil
    }

    func remove(_ value: String) {
        guard !busy else { return }
        allowlist.removeAll { $0 == value }
        review = nil
    }

    func cancel() { if !busy { review = nil } }

    // Hold the same edit guard as Gaming Mode while the process actor revalidates the app.
    func quitAdvised(_ row: ProcessRow, using processes: ProcessMonitorService) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await processes.quitAdvised(row, allowlist: allowlist)
            return true
        } catch {
            return false
        }
    }

    func prepare() async {
        guard !busy, session == nil else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            review = try await service.targets().map { target in
                var target = target
                let app = target.app
                if ProcessProtection.isProtected(app.name) {
                    target.app.status = .protected
                } else if app.status == .ready,
                          app.shouldKeep(allowlist, executable: target.row?.process.name ?? app.name) {
                    target.app.status = .kept
                }
                return target
            }
        } catch {
            message = "Couldn’t read running apps. Try again."
        }
    }

    func start() async {
        guard !busy, session == nil, let targets = review else { return }
        busy = true
        defer { busy = false }
        review = nil
        // Record the reviewed instances before any app receives a quit request.
        session = GamingSession(date: Date(), apps: targets.map(\.app))
        var waiting = [Int]()
        for (index, target) in targets.enumerated() where target.app.status == .ready {
            do {
                try await service.quit(target)
                session?.apps[index].status = .requested
                waiting.append(index)
            } catch {
                session?.apps[index].status = .skipped
            }
        }

        // One shared grace period. An app may still be displaying a save dialog.
        let deadline = ContinuousClock.now + gracePeriod
        while !waiting.isEmpty {
            for index in waiting where await service.terminated(targets[index]) {
                session?.apps[index].status = .closed
            }
            waiting.removeAll { session?.apps[$0].status == .closed }
            if waiting.isEmpty || ContinuousClock.now >= deadline || Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        for index in waiting { session?.apps[index].status = .running }
    }

    func exit() {
        guard !busy else { return }
        session?.active = false
        if session?.pending.isEmpty == true { session = nil }
    }

    func restore() async {
        guard !busy, let snapshot = session else { return }
        busy = true
        defer { busy = false }
        session?.active = false
        for (index, app) in snapshot.apps.enumerated() where app.status.restorable {
            do {
                try await service.restore(app)
                session?.apps[index].status = .restored
            } catch {
                session?.apps[index].status = .failed
            }
        }
        if session?.pending.isEmpty == true {
            session = nil
            message = "Previous apps restored or already running."
        }
    }

    func discard() {
        guard !busy, session?.active == false else { return }
        session = nil
    }
}
