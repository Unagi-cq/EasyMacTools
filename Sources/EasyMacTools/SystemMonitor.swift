import Foundation
import Combine
import Darwin
import IOKit
import IOKit.ps

struct CPUTicks: Equatable {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32

    func breakdown(since previous: CPUTicks) -> CPUReading? {
        let u = UInt64(user &- previous.user), s = UInt64(system &- previous.system)
        let n = UInt64(nice &- previous.nice), i = UInt64(idle &- previous.idle)
        let total = Double(u + s + n + i)
        guard total > 0 else { return nil }
        return CPUReading(user: Double(u) / total, system: Double(s) / total, nice: Double(n) / total)
    }

    func utilization(since previous: CPUTicks) -> Double? { breakdown(since: previous)?.utilization }
}

struct CPUReading {
    let user: Double
    let system: Double
    let nice: Double
    var utilization: Double { user + system + nice }
}

struct MemoryReading {
    let used: UInt64
    let total: UInt64
    let application: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cachedEstimate: UInt64
    var available: UInt64 { total - used }
    var utilization: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func estimate(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
                         compressedPages: UInt64, pageSize: UInt64, physicalMemory: UInt64, externalPages: UInt64 = 0) -> MemoryReading {
        let applicationPages = internalPages - min(internalPages, purgeablePages)
        let used = (applicationPages + wiredPages + compressedPages) * pageSize
        return MemoryReading(used: min(used, physicalMemory), total: physicalMemory,
                             application: applicationPages * pageSize, wired: wiredPages * pageSize,
                             compressed: compressedPages * pageSize,
                             cachedEstimate: (externalPages + purgeablePages) * pageSize)
    }
}

struct BatteryReading {
    let fraction: Double?
    let charging: Bool
    let pluggedIn: Bool
    let minutes: Int?
    let cycleCount: Int?
    let fullCapacity: Int?
    let designCapacity: Int?
    var capacityHealth: Double? {
        guard let fullCapacity, let designCapacity, fullCapacity > 0, designCapacity > 0 else { return nil }
        return Double(fullCapacity) / Double(designCapacity)
    }
}

struct NetworkCounters {
    let incoming: UInt64
    let outgoing: UInt64
    func rates(since previous: Self, elapsed: Double) -> NetworkReading? {
        guard elapsed > 0, incoming >= previous.incoming, outgoing >= previous.outgoing else { return nil }
        return NetworkReading(download: Double(incoming - previous.incoming) / elapsed,
                              upload: Double(outgoing - previous.outgoing) / elapsed)
    }
}
struct NetworkReading {
    let download: Double
    let upload: Double
}

final class SystemMonitor: ObservableObject {
    @Published private(set) var cpu: Double?
    @Published private(set) var cpuDetail: CPUReading?
    @Published private(set) var battery: BatteryReading?
    @Published private(set) var network: NetworkReading?
    private var networkPrevious: (time: TimeInterval, interfaces: [String: NetworkCounters])?
    private var preferenceSubscription: AnyCancellable?
    private(set) var interval: Double = 1
    @Published private(set) var memory: MemoryReading?
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    private var previous: CPUTicks?
    private var timer: Timer?
    private let host = mach_host_self()

    init(preferences: Preferences? = nil) {
        interval = preferences?.interval ?? 1
        sample()
        startTimer()
        preferenceSubscription = preferences?.$interval.removeDuplicates().sink { [weak self] value in
            self?.setInterval(value)
        }
    }

    private func setInterval(_ value: Double) {
        guard interval != value else { return }
        interval = value
        previous = nil
        networkPrevious = nil
        cpuHistory.removeAll()
        memoryHistory.removeAll()
        cpu = nil; cpuDetail = nil; network = nil
        sample()
        startTimer()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.sample()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    deinit {
        timer?.invalidate()
        mach_port_deallocate(mach_task_self_, host)
    }

    private func sample() {
        if let ticks = readCPUTicks() {
            if let previous, let detail = ticks.breakdown(since: previous) {
                cpuDetail = detail
                cpu = detail.utilization
                append(detail.utilization, to: &cpuHistory)
            }
            previous = ticks
        } else {
            cpu = nil
            cpuDetail = nil
            previous = nil
        }
        memory = readMemory()
        if let memory { append(memory.utilization, to: &memoryHistory) }
        battery = readBattery()
        sampleNetwork()
    }

    private func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > 60 { history.removeFirst(history.count - 60) }
    }

    private func readCPUTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1,
                        idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
    }

    private func readMemory() -> MemoryReading? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return .estimate(internalPages: UInt64(info.internal_page_count),
                         purgeablePages: UInt64(info.purgeable_count),
                         wiredPages: UInt64(info.wire_count),
                         compressedPages: UInt64(info.compressor_page_count),
                         pageSize: UInt64(vm_kernel_page_size),
                         physicalMemory: ProcessInfo.processInfo.physicalMemory,
                         externalPages: UInt64(info.external_page_count))
    }

    private func readBattery() -> BatteryReading? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = info[kIOPSCurrentCapacityKey] as? Double
            let max = info[kIOPSMaxCapacityKey] as? Double
            let fraction = current.flatMap { c in max.flatMap { m in m > 0 ? Swift.min(1, Swift.max(0, c / m)) : nil } }
            let charging = info[kIOPSIsChargingKey] as? Bool ?? false
            let pluggedIn = info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let minutes = info[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            let diagnostics = batteryDiagnostics()
            return BatteryReading(fraction: fraction, charging: charging, pluggedIn: pluggedIn,
                                  minutes: minutes.flatMap { $0 >= 0 ? $0 : nil },
                                  cycleCount: diagnostics.cycles, fullCapacity: diagnostics.full, designCapacity: diagnostics.design)
        }
        return nil
    }

    // Optional hardware details. Missing properties are never treated as zero.
    private func batteryDiagnostics() -> (cycles: Int?, full: Int?, design: Int?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return (nil, nil, nil) }
        defer { IOObjectRelease(service) }
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        let data = property("BatteryData") as? [String: Any]
        func integer(_ key: String) -> Int? { (property(key) as? NSNumber ?? data?[key] as? NSNumber)?.intValue }
        return (integer("CycleCount"), integer("AppleRawMaxCapacity"), integer("DesignCapacity"))
    }

    private func sampleNetwork() {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { network = nil; networkPrevious = nil; return }
        defer { freeifaddrs(head) }
        var interfaces: [String: NetworkCounters] = [:]
        var pointer = head
        while let entry = pointer {
            defer { pointer = entry.pointee.ifa_next }
            let item = entry.pointee
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let data = item.ifa_data, item.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: item.ifa_name)
            // Physical Wi-Fi/Ethernet interfaces: avoid loopback, tunnels and bridge double counting.
            guard name.hasPrefix("en") else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            interfaces[name] = NetworkCounters(incoming: UInt64(stats.ifi_ibytes), outgoing: UInt64(stats.ifi_obytes))
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { networkPrevious = (now, interfaces) }
        guard let prior = networkPrevious, !interfaces.isEmpty else { network = nil; return }
        let rates = interfaces.compactMap { name, counter in
            prior.interfaces[name].flatMap { counter.rates(since: $0, elapsed: now - prior.time) }
        }
        network = rates.isEmpty ? nil : NetworkReading(download: rates.reduce(0) { $0 + $1.download },
                                                       upload: rates.reduce(0) { $0 + $1.upload })
    }
}
