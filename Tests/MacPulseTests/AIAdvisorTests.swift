import Foundation
import Testing
@testable import MacPulse

struct AIAdvisorTests {
    private func row(_ name: String, pid: Int, cpu: Int, mb: Int) throws -> ProcessRow {
        let line = "\(pid) 1 501 \(cpu) \(mb * 1024) Mon Jan 1 10:00:00 2024 /Apps/\(name).app/Contents/MacOS/\(name)"
        let record = try #require(ProcessRecord(line[...]))
        return ProcessRow(record, app: AppRecord(sampleName: name, path: "/Apps/\(name).app"), members: [record])
    }

    @Test func offlineScenarios() throws {
        let rows = try [
            row("Zoom", pid: 93, cpu: 55, mb: 50),
            row("Editor", pid: 95, cpu: 2, mb: 5000),
            row("Messages", pid: 97, cpu: 12, mb: 50)
        ]
        func top(_ mode: AdvisorScenario, goal: String = "") -> String? {
            AIAdvisorService.ranked(rows, scenario: mode, goal: goal, allowlist: [], sample: true).first?.name
        }
        #expect(top(.gaming) == "Editor")
        #expect(top(.focus) == "Messages")
        #expect(top(.battery) == "Zoom")
        #expect(top(.call) == "Messages")
        #expect(top(.custom, goal: "Save battery and keep Zoom") == "Messages")
        #expect(top(.custom, goal: "Reduce RAM") == "Editor")
    }

    @Test func filtersEveryScenario() async throws {
        let blocked = ["Finder", "Dock", "WindowServer", "loginwindow", "kernel_task", "coreaudiod"]
        let rows = try (blocked + ["Steam", "Discord", "GeForceNOW", "Logi Options+"]).enumerated().map {
            try row($0.element, pid: 100 + $0.offset, cpu: 90, mb: 500)
        }
        for item in rows.prefix(blocked.count) {
            #expect(ProcessMonitorService.isProtected(item))
        }
        for mode in AdvisorScenario.allCases {
            let results = AIAdvisorService.ranked(rows, scenario: mode, goal: "quit everything",
                                                  allowlist: GamingApp.defaults, sample: true)
            #expect(results.isEmpty)
        }
        let service = ProcessMonitorService()
        for item in rows {
            await #expect(throws: ProcessMonitorService.MonitorError.locked) {
                try await service.quitAdvised(item, allowlist: GamingApp.defaults)
            }
        }
    }

    @Test @MainActor func rechecksAllowlistBeforeDisplay() async throws {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let gaming = GamingModeManager(store: store)
        let monitor = SystemMonitor()
        monitor.demoMode = true
        let advisor = AIAdvisorService(gaming: gaming, monitor: monitor)
        await advisor.analyze()
        #expect(advisor.recommendations.map(\.name) == ["Browser"])
        gaming.add("browser helper")
        #expect(advisor.recommendations.isEmpty)
        advisor.scenario = .custom
        #expect(advisor.status == nil)
    }

    @Test func strictRequestAndConfiguration() throws {
        var config = AdvisorConfiguration()
        config.enabled = true
        #expect(!config.ready)
        config.key = "test-token"
        config.endpoint = "http://example.com/v1/chat/completions"
        #expect(!config.ready)
        config.endpoint = "http://localhost:8080/v1/chat/completions"
        let app = try row("Editor", pid: 100, cpu: 20, mb: 200)
        let request = try StructuredAdvisor.request(config, goal: "Gaming", rows: [app])
        let body = try #require(request.httpBody)
        let text = String(decoding: body, as: UTF8.self)
        #expect(!text.contains("test-token"))
        #expect(!text.contains("MacOS"))
        #expect(text.contains("Editor"))
        let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let format = try #require(object["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let schema = try #require(format["json_schema"] as? [String: Any])
        #expect(schema["strict"] as? Bool == true)
    }

    @Test func failedProviderPreservesLocalRanking() async throws {
        let rows = try [row("Editor", pid: 99, cpu: 15, mb: 200), row("Mail", pid: 98, cpu: 8, mb: 30)]
        var config = AdvisorConfiguration()
        config.enabled = true
        config.key = "test-token"
        let fallback = await StructuredAdvisor.select(config, goal: "Gaming", rows: rows) { _ in
            throw URLError(.timedOut)
        }
        #expect(fallback.apps.map(\.id) == rows.map(\.id))
        #expect(fallback.source.contains("Offline"))
        config.key = ""
        let offline = await StructuredAdvisor.select(config, goal: "Gaming", rows: rows) { _ in
            Issue.record("A missing key must not result in a request")
            return Data()
        }
        #expect(offline.apps.map(\.id) == rows.map(\.id))
    }

    @Test func providerCanOnlyRankKnownIndices() throws {
        func reply(_ content: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
        }
        let good = try reply(#"{"indices":[1,0]}"#)
        #expect(try StructuredAdvisor.decode(good, count: 2) == [1, 0])
        for value in ["[0,0]", "[-1]", "[2]", "[0,1,2,3]", #"["Finder"]"#] {
            let bad = try reply("{\"indices\":\(value)}")
            #expect(throws: (any Error).self) { try StructuredAdvisor.decode(bad, count: 2) }
        }
    }
}
