import Darwin
import Foundation
import Observation

@MainActor @Observable
final class SystemMonitor {
    private(set) var metrics = SystemMetrics.sample
    private(set) var isSample = true
    var demoMode = false {
        didSet { previous = nil; refresh() }
    }
    @ObservationIgnored private var previous: Ticks?

    init() { refresh() }

    func run() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            refresh()
        }
    }

    func refresh() {
        let total = ProcessInfo.processInfo.physicalMemory
        guard !demoMode, total > 0, let used = memoryUsage(), let ticks = cpuTicks() else {
            previous = nil
            metrics = .sample
            isSample = true
            return
        }

        let cpu = previous.flatMap { ticks.usage(since: $0) }
        previous = ticks
        metrics = SystemMetrics(usedBytes: min(used, total), totalBytes: total,
                                cpu: cpu, thermal: ProcessInfo.processInfo.thermalState)
        isSample = false
    }

    private func memoryUsage() -> UInt64? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // Estimate non-reclaimable usage from active, wired and compressed pages.
        let pages = UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return (pages - min(pages, UInt64(vm.purgeable_count))) * UInt64(getpagesize())
    }

    private struct Ticks {
        let user, system, idle, nice: UInt32

        func usage(since old: Self) -> Double? {
            // Each kernel counter wraps independently.
            let busy = UInt64(user &- old.user) + UInt64(system &- old.system) + UInt64(nice &- old.nice)
            let total = busy + UInt64(idle &- old.idle)
            return total > 0 ? Double(busy) / Double(total) : nil
        }
    }

    private func cpuTicks() -> Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return Ticks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }
}
