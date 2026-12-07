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

struct BatteryReading: Equatable {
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

extension NetworkCounters {
    // getifaddrs only exposes 32-bit if_data, which wraps every 4 GiB.
    static func readPhysicalInterfaces() -> [String: NetworkCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        // The table can grow between the two calls. Leave headroom instead of retrying.
        length += length / 8
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }

        var interfaces: [String: NetworkCounters] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let messageLength = Int(header.ifm_msglen)
                guard messageLength > 0 else { break }
                defer { offset += messageLength }
                guard header.ifm_type == UInt8(RTM_IFINFO2),
                      offset + MemoryLayout<if_msghdr2>.size <= length else { continue }
                let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard message.ifm_flags & IFF_UP != 0 else { continue }
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(message.ifm_index), &name) != nil else { continue }
                let interface = String(cString: name)
                // Physical Wi-Fi/Ethernet interfaces: avoid loopback, tunnels and bridge double counting.
                guard interface.hasPrefix("en") else { continue }
                interfaces[interface] = NetworkCounters(incoming: message.ifm_data.ifi_ibytes,
                                                        outgoing: message.ifm_data.ifi_obytes)
            }
        }
        return interfaces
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
    private var batteryDiagnosticsCache: (time: TimeInterval, value: (cycles: Int?, full: Int?, design: Int?))?
    private static let batteryDiagnosticsLifetime: TimeInterval = 300
    private var powerSourceObserver: CFRunLoopSource?

    init(preferences: Preferences? = nil) {
        interval = preferences?.interval ?? 1
        battery = readBattery()
        sample()
        startTimer()
        observePowerSources()
        // CPU and network are deltas and need two samples; establish the first value
        // quickly so the menu bar doesn't sit on a dash for a whole interval.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.sample()
        }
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
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.sample()
        }
        // Let macOS coalesce wakeups; samples use elapsed time, not wall-clock ticks.
        timer.tolerance = interval * 0.1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit {
        timer?.invalidate()
        if let powerSourceObserver { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSourceObserver, .commonModes) }
        mach_port_deallocate(mach_task_self_, host)
    }

    private func observePowerSources() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<SystemMonitor>.fromOpaque(context).takeUnretainedValue().refreshBattery()
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSourceObserver = source
    }

    private func refreshBattery() {
        let reading = readBattery()
        if battery != reading { battery = reading }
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
            let diagnostics = cachedBatteryDiagnostics()
            return BatteryReading(fraction: fraction, charging: charging, pluggedIn: pluggedIn,
                                  minutes: minutes.flatMap { $0 >= 0 ? $0 : nil },
                                  cycleCount: diagnostics.cycles, fullCapacity: diagnostics.full, designCapacity: diagnostics.design)
        }
        return nil
    }

    // Cycle count and capacities change over hours. Refresh at most every five minutes.
    private func cachedBatteryDiagnostics() -> (cycles: Int?, full: Int?, design: Int?) {
        let now = ProcessInfo.processInfo.systemUptime
        if let cache = batteryDiagnosticsCache, now - cache.time < Self.batteryDiagnosticsLifetime {
            return cache.value
        }
        let value = batteryDiagnostics()
        batteryDiagnosticsCache = (now, value)
        return value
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
        guard let interfaces = NetworkCounters.readPhysicalInterfaces() else {
            network = nil; networkPrevious = nil; return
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
