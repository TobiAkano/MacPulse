import Foundation
import Testing
@testable import MacPulse

private actor SimulatedApps: GamingService {
    var quits: [String] = []
    var restores: [String] = []
    let staysOpen: String?

    init(staysOpen: String? = nil) { self.staysOpen = staysOpen }

    func targets() -> [GamingTarget] {
        let names = ["Discord", "STEAM", "GeForceNOW", "Logi Options+", "WindowServer",
                     "Finder", "Dock", "loginwindow", "kernel_task", "coreaudiod",
                     "Editor", "Browser", "Refuses", "Music"]
        return names.enumerated().map { index, name in
            let app = GamingApp(id: pid_t(index + 10), name: name, path: "/Apps/\(name).app",
                                bundleID: "test.\(name)", status: .ready)
            return GamingTarget(app: app, row: nil)
        }
    }

    func quit(_ target: GamingTarget) throws {
        quits.append(target.app.name)
        if target.app.name == "Refuses" { throw ProcessMonitorService.MonitorError.quitFailed }
    }

    func terminated(_ target: GamingTarget) -> Bool { target.app.name != staysOpen }

    func restore(_ app: GamingApp) throws {
        restores.append(app.name)
        if app.name == "Browser" && restores.filter({ $0 == "Browser" }).count == 1 {
            throw ProcessMonitorService.MonitorError.unavailable
        }
    }
}

@MainActor
struct GamingModeTests {
    @Test func timeoutLeavesUnresponsiveAppAlone() async throws {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let apps = SimulatedApps(staysOpen: "Editor")
        let manager = GamingModeManager(service: apps, store: store, gracePeriod: .zero)
        await manager.prepare()
        await manager.start()
        #expect(manager.session?.apps.filter { $0.status == .running }.map(\.name) == ["Editor"])
        #expect(await apps.quits.filter { $0 == "Editor" }.count == 1)
        #expect(manager.session?.active == true)
    }

    @Test func snapshotAndRestoreAfterRestart() async throws {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let apps = SimulatedApps()
        let manager = GamingModeManager(service: apps, store: store)
        manager.add(" test.Music ")
        await manager.prepare()
        #expect(manager.candidates.map(\.name) == ["Editor", "Browser", "Refuses"])
        await manager.start()
        #expect(await apps.quits == ["Editor", "Browser", "Refuses"])
        #expect(manager.session?.apps.count == 14)
        #expect(manager.session?.apps.filter { $0.status == .protected }.count == 6)
        #expect(manager.session?.pending.map(\.name) == ["Editor", "Browser"])
        manager.exit()
        let recovered = GamingModeManager(service: apps, store: store)
        #expect(recovered.session?.active == false)
        #expect(recovered.allowlist.contains("test.Music"))
        await recovered.restore()
        #expect(recovered.session?.pending.map(\.name) == ["Browser"])
        await recovered.restore()
        #expect(await apps.restores == ["Editor", "Browser", "Browser"])
        #expect(recovered.session == nil)
        #expect(GamingModeManager(service: apps, store: store).session == nil)
    }

    @Test func editsInvalidateReviewAndRestoreExits() async throws {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let apps = SimulatedApps()
        let manager = GamingModeManager(service: apps, store: store)
        await manager.prepare()
        manager.add("Browser")
        await manager.start()
        #expect(await apps.quits.isEmpty)
        manager.remove("Steam")
        await manager.prepare()
        await manager.start()
        #expect(await apps.quits == ["STEAM", "Editor", "Refuses", "Music"])
        await manager.restore()
        #expect(await apps.restores == ["STEAM", "Editor", "Music"])
        #expect(manager.session == nil)
    }
}
