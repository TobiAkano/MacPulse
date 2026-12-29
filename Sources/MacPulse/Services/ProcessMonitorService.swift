import AppKit

actor ProcessMonitorService {
    enum MonitorError: LocalizedError {
        case unavailable, locked, quitFailed

        var errorDescription: String? {
            switch self {
            case .unavailable: "Couldn’t read the process list. Retrying in two seconds."
            case .locked: "This app is protected, unavailable, or has restarted."
            case .quitFailed: "macOS declined the quit request."
            }
        }
    }

    func monitor(deliver: @MainActor @Sendable (ProcessSnapshot?) -> Void) async {
        while !Task.isCancelled {
            let next = ContinuousClock.now + .seconds(2)
            let reading = try? snapshot()
            guard !Task.isCancelled else { return }
            await deliver(reading)
            do { try await Task.sleep(until: next, clock: .continuous) }
            catch { return }
        }
    }

    func snapshot() throws -> ProcessSnapshot {
        try autoreleasepool {
            var apps = [pid_t: AppRecord]()
            for app in NSWorkspace.shared.runningApplications {
                guard !app.isTerminated, app.processIdentifier > 1,
                      let bundle = app.bundleURL, bundle.pathExtension == "app",
                      app.activationPolicy == .regular ||
                        (app.activationPolicy == .accessory && !bundle.path.contains(".app/")) else { continue }
                apps[app.processIdentifier] = AppRecord(app, path: bundle.path)
            }

            let command = Process()
            command.executableURL = URL(fileURLWithPath: "/bin/ps")
            command.arguments = ["-Aww", "-o", "pid=,ppid=,uid=,%cpu=,rss=,lstart=,comm="]
            command.environment = ["LC_ALL": "C"]
            let output = Pipe()
            command.standardOutput = output
            command.standardError = FileHandle.nullDevice
            try command.run()
            // Drain before waiting so a full pipe cannot block ps.
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            command.waitUntilExit()
            guard command.terminationStatus == 0 else { throw MonitorError.unavailable }
            let processes = String(decoding: data, as: UTF8.self)
                .split(separator: "\n")
                .compactMap(ProcessRecord.init)
                .filter { $0.pid != command.processIdentifier }
            guard !processes.isEmpty else { throw MonitorError.unavailable }
            return ProcessSnapshot(processes: processes, apps: apps)
        }
    }

    func requestQuit(_ row: ProcessRow) throws {
        // NSRunningApplication equality checks the app instance, even after PID reuse.
        guard row.canQuit, let original = row.app?.quitTarget,
              let live = NSRunningApplication(processIdentifier: row.pid),
              live.isEqual(original), !live.isTerminated, live.activationPolicy == .regular,
              !ProcessProtection.isProtected(live),
              live.executableURL?.path == row.process.path else { throw MonitorError.locked }
        guard live.terminate() else { throw MonitorError.quitFailed }
    }
}
