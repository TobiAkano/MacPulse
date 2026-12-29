import Darwin
import Foundation
import IOKit
import IOKit.ps

actor PerformanceSampler {
    private var ticks: CPUTicks?
    private var disk: TransferSample?
    private var network: TransferSample?
    private var lastTime: Double?

    func read(demo: Bool) -> SystemMetrics? {
        autoreleasepool {
            let time = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
            if demo || lastTime.map({ time - $0 > PerformanceHistory.window }) == true {
                ticks = nil
                disk = nil
                network = nil
            }
            lastTime = time
            if demo { return nil }
            let total = ProcessInfo.processInfo.physicalMemory
            guard total > 0, let (memory, used) = memoryUsage(), let current = cpuTicks() else {
                ticks = nil
                disk = nil
                network = nil
                return nil
            }
            let drives = TransferSample(time: time, devices: diskCounters())
            let interfaces = TransferSample(time: time, devices: networkCounters())
            defer { ticks = current; disk = drives; network = interfaces }
            return SystemMetrics(time: time, usedBytes: min(used, total), totalBytes: total,
                                 usage: ticks.flatMap { current.usage(since: $0) },
                                 memory: memory, power: powerStatus(),
                                 disk: disk.flatMap { drives.rate(since: $0) },
                                 network: network.flatMap { interfaces.rate(since: $0) },
                                 thermal: ProcessInfo.processInfo.thermalState)
        }
    }

    private func memoryUsage() -> (MemoryUsage, UInt64)? {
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
        let page = UInt64(getpagesize())
        var swap = xsw_usage()
        var size = MemoryLayout.size(ofValue: swap)
        let hasSwap = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
        let memory = MemoryUsage(active: UInt64(vm.active_count) * page,
                                 wired: UInt64(vm.wire_count) * page,
                                 compressed: UInt64(vm.compressor_page_count) * page,
                                 swap: hasSwap ? swap.xsu_used : nil)
        let used = memory.active + memory.wired + memory.compressed
        return (memory, used - min(used, UInt64(vm.purgeable_count) * page))
    }

    private func cpuTicks() -> CPUTicks? {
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
        return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }
}

private extension PerformanceSampler {
    func diskCounters() -> [UInt64: ByteCounters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var devices = [UInt64: ByteCounters]()
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { break }
            defer { IOObjectRelease(device) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(device, &id) == KERN_SUCCESS,
                  let stats = IORegistryEntryCreateCFProperty(device, "Statistics" as CFString, nil, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let read = stats["Bytes (Read)"] as? UInt64,
                  let written = stats["Bytes (Write)"] as? UInt64 else { continue }
            devices[id] = ByteCounters(incoming: read, outgoing: written)
        }
        return devices
    }

    func networkCounters() -> [UInt64: ByteCounters] {
        // NET_RT_IFLIST2 exposes 64-bit interface counters, unlike getifaddrs.
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return [:] }
        var data = Data(count: length)
        return data.withUnsafeMutableBytes { bytes in
            guard sysctl(&mib, 6, bytes.baseAddress, &length, nil, 0) == 0 else { return [:] }
            var result = [UInt64: ByteCounters]()
            var offset = 0
            while offset + 4 <= length {
                let size = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard size >= 4, size <= length - offset else { break }
                defer { offset += size }
                guard bytes[offset + 3] == RTM_IFINFO2, size >= MemoryLayout<if_msghdr2>.size else { continue }
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard header.ifm_flags & IFF_UP != 0, header.ifm_flags & IFF_LOOPBACK == 0,
                      header.ifm_flags & IFF_POINTOPOINT == 0 else { continue }
                result[UInt64(header.ifm_index)] = ByteCounters(incoming: header.ifm_data.ifi_ibytes,
                                                               outgoing: header.ifm_data.ifi_obytes)
            }
            return result
        }
    }

    func powerStatus() -> PowerStatus {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return PowerStatus(source: "Unavailable", charge: nil, charging: false)
        }
        let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? ?? "Unknown"
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for item in sources {
            guard let fields = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  fields[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = fields[kIOPSCurrentCapacityKey] as? Double,
                  let maximum = fields[kIOPSMaxCapacityKey] as? Double, maximum > 0 else { continue }
            return PowerStatus(source: source, charge: current / maximum,
                               charging: fields[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return PowerStatus(source: source, charge: nil, charging: false)
    }
}
