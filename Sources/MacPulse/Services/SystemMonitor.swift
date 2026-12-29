import Foundation
import Observation

@MainActor @Observable
final class SystemMonitor {
    private let sampler = PerformanceSampler()
    private(set) var history = PerformanceHistory()
    private(set) var isSample = true
    var metrics: SystemMetrics { history.points.last ?? .sample }
    var demoMode = false {
        didSet {
            history = PerformanceHistory()
            isSample = true
        }
    }

    func run() async {
        while !Task.isCancelled {
            let next = ContinuousClock.now + .seconds(2)
            let demo = demoMode
            let reading = await sampler.read(demo: demo)
            guard demo == demoMode else { continue }
            if isSample != (reading == nil) {
                history = PerformanceHistory()
                isSample = reading == nil
            }
            history.append(reading ?? .demo(at: (history.points.last?.time ?? -2) + 2))
            do { try await Task.sleep(until: next, clock: .continuous) }
            catch { return }
        }
    }
}
