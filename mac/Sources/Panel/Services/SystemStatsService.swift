import Foundation
import IOKit
import IOKit.ps
import Combine

struct SystemSnapshot {
    var cpuPercent: Double = 0
    var memPercent: Double = 0
    var diskPercent: Double = 0
    var netRxPerSec: Double = 0
    var netTxPerSec: Double = 0
    var batteryPercent: Double? = nil
    var batteryCharging: Bool = false
    var gpuPercent: Double? = nil
    var hostname: String = Host.current().localizedName ?? "Mac"
}

@MainActor
final class SystemStatsService: ObservableObject {
    static let shared = SystemStatsService()
    @Published var snapshot = SystemSnapshot()

    private var timer: Timer?
    private var lastTicks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?
    private var lastNet: (rx: UInt64, tx: UInt64)?
    private var lastTime: TimeInterval = 0

    private init() {}

    func start() {
        guard timer == nil else { return }
        snapshot.hostname = Host.current().localizedName ?? "Mac"
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    private func sample() {
        let now = Date().timeIntervalSince1970
        let dt = max(0.1, now - lastTime)
        lastTime = now

        if let (cpu, mem) = sampleCPUAndMemory() {
            snapshot.cpuPercent = cpu
            snapshot.memPercent = mem
        }
        snapshot.diskPercent = sampleDisk()
        if let (rx, tx) = sampleNetwork() {
            if let last = lastNet {
                snapshot.netRxPerSec = max(0, Double(rx - last.rx) / dt)
                snapshot.netTxPerSec = max(0, Double(tx - last.tx) / dt)
            }
            lastNet = (rx, tx)
        }
        sampleBattery()
        snapshot.gpuPercent = sampleGPU()
    }

    private func sampleCPUAndMemory() -> (Double, Double)? {
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info_data_t()
        let hostPort = mach_host_self()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        if rc == KERN_SUCCESS {
            let user = info.cpu_ticks.0
            let system = info.cpu_ticks.1
            let idle = info.cpu_ticks.2
            let nice = info.cpu_ticks.3
            if let prev = lastTicks {
                let dUser = Double(user &- prev.user)
                let dSys = Double(system &- prev.system)
                let dIdle = Double(idle &- prev.idle)
                let dNice = Double(nice &- prev.nice)
                let total = dUser + dSys + dIdle + dNice
                if total > 0 {
                    snapshot.cpuPercent = ((dUser + dSys + dNice) / total * 100).rounded()
                }
            }
            lastTicks = (user, system, idle, nice)
        }

        var vm = vm_statistics64_data_t()
        var vmSize = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let vmRc = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmSize)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &vmSize)
            }
        }
        if vmRc == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let active = Double(vm.active_count) * page
            let wired = Double(vm.wire_count) * page
            let compressed = Double(vm.compressor_page_count) * page
            let total = Double(ProcessInfo.processInfo.physicalMemory)
            if total > 0 {
                snapshot.memPercent = ((active + wired + compressed) / total * 100).rounded()
            }
        }
        return (snapshot.cpuPercent, snapshot.memPercent)
    }

    private func sampleDisk() -> Double {
        do {
            let values = try URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
            if let total = values.volumeTotalCapacity, let avail = values.volumeAvailableCapacity, total > 0 {
                return (Double(total - avail) / Double(total) * 100).rounded()
            }
        } catch {}
        return snapshot.diskPercent
    }

    private func sampleNetwork() -> (UInt64, UInt64)? {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
        defer { freeifaddrs(ifaddrPtr) }
        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let addr = cursor {
            defer { cursor = addr.pointee.ifa_next }
            guard let sa = addr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK) else { continue }
            let name = String(cString: addr.pointee.ifa_name)
            if name == "lo0" { continue }
            guard let data = addr.pointee.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            rx += UInt64(stats.ifi_ibytes)
            tx += UInt64(stats.ifi_obytes)
        }
        return (rx, tx)
    }

    private func sampleBattery() {
        let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        for src in sources ?? [] {
            guard let desc = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any] else { continue }
            if let cap = desc[kIOPSCurrentCapacityKey as String] as? Int, let max = desc[kIOPSMaxCapacityKey as String] as? Int, max > 0 {
                snapshot.batteryPercent = Double(cap) / Double(max) * 100
                snapshot.batteryCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
                return
            }
        }
        snapshot.batteryPercent = nil
    }

    private func sampleGPU() -> Double? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var util: Double?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let props = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let busy = props["Device Utilization %"] as? Int {
                    util = Double(busy)
                    break
                }
                if let busy = props["GPU Busy"] as? Double {
                    util = busy
                    break
                }
            }
        }
        return util
    }
}
