import Foundation
import os
import Testing
@testable import MacPulse

private struct TestStartupSystem: StartupSystem {
    struct State {
        var entries: [LoginEntry] = []
        var states: [String: Bool] = [:]
        var denyLogin = false
        var denyChanges = false
    }

    let state = OSAllocatedUnfairLock(initialState: State())

    func loginItems() throws -> [LoginEntry] {
        try state.withLock {
            if $0.denyLogin { throw StartupError.command }
            return $0.entries
        }
    }

    func setLogin(_ entry: LoginEntry, enabled: Bool) throws {
        try state.withLock {
            if $0.denyChanges { throw StartupError.command }
            if enabled { $0.entries.append(entry) }
            else { $0.entries.removeAll { $0 == entry } }
        }
    }

    func overrides() -> [String: Bool] { state.withLock { $0.states } }
    func loadedLabels() -> Set<String> { ["test.agent"] }
    func setAgent(_ label: String, enabled: Bool) throws {
        try state.withLock {
            if $0.denyChanges { throw StartupError.command }
            $0.states[label] = enabled
        }
    }
}

struct StartupManagerTests {
    private let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let system = TestStartupSystem()
    private var manager: StartupManagerService { StartupManagerService(library: library, system: system) }
    private var agents: URL { library.appendingPathComponent("LaunchAgents") }
    private var backup: URL { library.appendingPathComponent("Application Support/MacPulse/StartupBackups.json") }

    private func fixture(_ name: String = "agent", label: String = "test.agent", disabled: Bool = false) throws -> URL {
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        let url = agents.appendingPathComponent(name + ".plist")
        try PropertyListSerialization.data(fromPropertyList: [
            "Label": label, "ProgramArguments": ["/Users/test/Example App", "--test"], "Disabled": disabled
        ], format: .binary, options: 0).write(to: url)
        return url
    }

    @Test func reversibleAgent() async throws {
        defer { try? FileManager.default.removeItem(at: library) }
        let url = try fixture()
        let data = try Data(contentsOf: url)
        let item = try #require(await manager.scan().items.first)
        #expect(item.enabled == true)
        #expect(item.loaded == true)
        #expect(item.executable == "/Users/test/Example App")
        try await manager.setEnabled(false, for: item)
        let off = try #require(await manager.scan().items.first)
        #expect(off.enabled == false)
        #expect(off.loaded == true)
        #expect(try Data(contentsOf: url) == data)
        #expect(try String(contentsOf: backup, encoding: .utf8).contains("test.agent"))
        try await manager.setEnabled(true, for: off)
        #expect(system.overrides()["test.agent"] == true)
        #expect(try Data(contentsOf: url) == data)
    }

    @Test func loginRoundTripAcrossRestart() async throws {
        defer { try? FileManager.default.removeItem(at: library) }
        let target = library.appendingPathComponent("A 'quoted' App.app")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let entry = LoginEntry(name: "Example", path: target.path, hidden: true)
        system.state.withLock { $0.entries = [entry] }
        let item = try #require(await manager.scan().items.first)
        try await manager.setEnabled(false, for: item)
        #expect(try system.loginItems().isEmpty)
        let saved = try #require(await manager.scan().items.first)
        #expect(saved.enabled == false)
        #expect(saved.login == entry)
        try await manager.setEnabled(true, for: saved)
        #expect(try system.loginItems() == [entry])
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func rejectUnsafePlists() async throws {
        defer { try? FileManager.default.removeItem(at: library) }
        let url = try fixture()
        try FileManager.default.createSymbolicLink(at: agents.appendingPathComponent("link.plist"), withDestinationURL: url)
        try Data("broken".utf8).write(to: agents.appendingPathComponent("broken.plist"))
        _ = try fixture("duplicate")
        _ = try fixture("invalid", label: "other/service")
        _ = try fixture("protected", label: "com.apple.Dock")
        let items = await manager.scan().items
        #expect(items.count == 6)
        for item in items {
            #expect(item.lock != nil)
            await #expect(throws: StartupError.changed) { try await manager.setEnabled(false, for: item) }
        }
        #expect(system.overrides().isEmpty)
    }

    @Test func staleOrUnavailableState() async throws {
        defer { try? FileManager.default.removeItem(at: library) }
        _ = try fixture(disabled: true)
        system.state.withLock { $0.denyLogin = true }
        let report = await manager.scan()
        #expect(!report.notices.isEmpty)
        let item = try #require(report.items.first)
        #expect(item.enabled == false)
        _ = try fixture(label: "changed")
        await #expect(throws: StartupError.changed) { try await manager.setEnabled(true, for: item) }
        let changed = try #require(await manager.scan().items.first)
        system.state.withLock { $0.denyChanges = true }
        await #expect(throws: StartupError.command) { try await manager.setEnabled(false, for: changed) }
        #expect(system.overrides().isEmpty)
        try Data("corrupt".utf8).write(to: backup)
        #expect(await manager.scan().items.first?.lock != nil)
    }

    @Test func launchctlOutput() throws {
        let states = try MacStartupSystem.parseOverrides("""
            disabled services = {
                "demo" => disabled
                "test.agent" => enabled
            }
            """)
        #expect(states == ["demo": false, "test.agent": true])
        #expect(throws: StartupError.command) { try MacStartupSystem.parseOverrides("unknown") }
    }
}
