import Foundation
import Darwin
import IOKit
import IOKit.ps
import SystemConfiguration

private struct XswUsage {
    var total: UInt64 = 0
    var available: UInt64 = 0
    var used: UInt64 = 0
    var pageSize: Int32 = 0
    var encrypted: Int32 = 0
}

private func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size + 1)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(cString: buffer)
}

private func sysctlInt32(_ name: String) -> Int32? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return value
}

private func sysctlUInt64(_ name: String) -> UInt64? {
    var value: UInt64 = 0
    var size = MemoryLayout<UInt64>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return value
}

final class SystemSampler {
    private let smc = SMC()

    private var previousCPUTicks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?
    private var previousCoreTicks: [[UInt32]] = []

    private var previousNetwork: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var primaryInterfaceCache: (name: String, at: Date)?
    private var cachedIP: (value: String, at: Date)?

    private var previousDisk: (read: UInt64, write: UInt64)?

    private struct ProcessTicks {
        var cpu: UInt64
        var read: UInt64
        var written: UInt64
        var at: TimeInterval
    }
    private var previousProcessTicks: [Int32: ProcessTicks] = [:]
    private var lastProcessDate = Date.distantPast
    private var cachedNetworkDetails: (gateway: String, dns: String, at: Date)?
    /// rusage CPU counters are in mach absolute-time ticks, not nanoseconds:
    /// on Apple silicon one second is 24M ticks, so they must be converted.
    private let ticksPerSecond: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        guard timebase.numer > 0 else { return 1_000_000_000 }
        return 1_000_000_000.0 * Double(timebase.denom) / Double(timebase.numer)
    }()
    private var cachedProcesses: [ProcessSample] = []

    private let machineModel = sysctlString("hw.model") ?? "Mac"
    private let chipName: String = {
        if let brand = sysctlString("machdep.cpu.brand_string") { return brand }
        return sysctlString("hw.model") ?? "Mac"
    }()
    private let coreCount = ProcessInfo.processInfo.processorCount
    private let perfCores = Int(sysctlInt32("hw.perflevel0.physicalcpu") ?? 0)
    private let effCores = Int(sysctlInt32("hw.perflevel1.physicalcpu") ?? 0)
    private let totalMemory = Double(ProcessInfo.processInfo.physicalMemory)

    // MARK: Entry

    func sample(includeProcesses: Bool) -> Snapshot {
        var s = Snapshot()
        s.timestamp = Date()
        s.uptime = ProcessInfo.processInfo.systemUptime
        s.machine = machineModel
        s.chip = chipName
        s.cpu = sampleCPU()
        s.memory = sampleMemory()
        s.network = sampleNetwork()
        s.disk = sampleDisk()
        s.sensors = smc.sample()
        s.battery = sampleBattery()

        let procs = includeProcesses ? sampleProcesses() : cachedProcesses
        s.processes = Array(procs.sorted { $0.cpu > $1.cpu }.prefix(8))
        s.memProcesses = Array(procs.sorted { $0.memory > $1.memory }.prefix(6))
        s.diskProcesses = Array(procs.sorted { ($0.diskRead + $0.diskWrite) > ($1.diskRead + $1.diskWrite) }.prefix(4))
        return s
    }

    // MARK: CPU

    private func sampleCPU() -> CPUSample {
        var cpu = CPUSample()
        cpu.coreCount = coreCount
        cpu.perfCores = perfCores
        cpu.effCores = effCores

        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }

        if kr == KERN_SUCCESS {
            let ticks = (load.cpu_ticks.0, load.cpu_ticks.1, load.cpu_ticks.2, load.cpu_ticks.3)
            if let prev = previousCPUTicks {
                let dUser = Double(ticks.0 &- prev.user)
                let dSystem = Double(ticks.1 &- prev.system)
                let dIdle = Double(ticks.2 &- prev.idle)
                let dNice = Double(ticks.3 &- prev.nice)
                let total = dUser + dSystem + dIdle + dNice
                if total > 0 {
                    cpu.user = (dUser + dNice) / total * 100
                    cpu.system = dSystem / total * 100
                    cpu.usage = min(100, max(0, 100 - dIdle / total * 100))
                }
            }
            previousCPUTicks = ticks
        }

        // Per-core ladder
        var coreCountNatural: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &coreCountNatural, &info, &infoCount) == KERN_SUCCESS,
           let info {
            let cores = Int(coreCountNatural)
            var current: [[UInt32]] = []
            var usages: [Double] = []
            for i in 0..<cores {
                let base = i * Int(CPU_STATE_MAX)
                let user = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
                let system = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
                let idle = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
                let nice = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
                current.append([user, system, idle, nice])
                if i < previousCoreTicks.count {
                    let prev = previousCoreTicks[i]
                    let total = Double(user &- prev[0] + system &- prev[1] + idle &- prev[2] + nice &- prev[3])
                    let work = Double(user &- prev[0] + system &- prev[1] + nice &- prev[3])
                    usages.append(total > 0 ? min(100, work / total * 100) : 0)
                } else {
                    usages.append(0)
                }
            }
            previousCoreTicks = current
            cpu.cores = usages

            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), size)
        }

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            cpu.load1 = loads[0]
            cpu.load5 = loads[1]
            cpu.load15 = loads[2]
        }
        return cpu
    }

    // MARK: Memory

    private func sampleMemory() -> MemorySample {
        var m = MemorySample()
        m.total = totalMemory

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return m }

        let page = Double(vm_kernel_page_size)
        let free = Double(stats.free_count) * page
        let active = Double(stats.active_count) * page
        let inactive = Double(stats.inactive_count) * page
        let wired = Double(stats.wire_count) * page
        let compressed = Double(stats.compressor_page_count) * page
        let app = Double(stats.internal_page_count) * page - Double(stats.purgeable_count) * page

        m.wired = wired
        m.compressed = compressed
        m.app = max(0, app)
        m.used = m.app + wired + compressed
        _ = active
        m.free = free
        m.cached = max(0, inactive + Double(stats.speculative_count) * page)

        var swap = XswUsage()
        var swapSize = MemoryLayout<XswUsage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            m.swapUsed = Double(swap.used)
            m.swapTotal = Double(swap.total)
        }

        m.pressure = Int(sysctlInt32("kern.memorystatus_vm_pressure_level") ?? 1)
        return m
    }

    // MARK: Network

    private func sampleNetwork() -> NetworkSample {
        var n = NetworkSample()
        let primary = primaryInterface()
        let now = Date()
        if primaryInterfaceCache == nil || now.timeIntervalSince(primaryInterfaceCache!.at) > 10 {
            primaryInterfaceCache = (primary, now)
        }
        n.interface = primary
        n.ip = ipAddress(of: primary) ?? "—"
        let details = networkDetails()
        n.gateway = details.gateway
        n.dns = details.dns

        var current: [String: (rx: UInt64, tx: UInt64)] = [:]
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
            defer { freeifaddrs(first) }
            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let p = ptr {
                defer { ptr = p.pointee.ifa_next }
                guard let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) else { continue }
                let name = String(cString: p.pointee.ifa_name)
                guard name.hasPrefix("en") || name == primary else { continue }
                guard let data = p.pointee.ifa_data else { continue }
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                current[name] = (rx: UInt64(d.ifi_ibytes), tx: UInt64(d.ifi_obytes))
            }
        }

        var rxDelta: Double = 0
        var txDelta: Double = 0
        var rxTotal: UInt64 = 0
        var txTotal: UInt64 = 0
        var perInterface: [InterfaceStat] = []
        let hadPrevious = !previousNetwork.isEmpty
        for (name, value) in current {
            rxTotal &+= value.rx
            txTotal &+= value.tx
            var dRx: Double = 0
            var dTx: Double = 0
            if let prev = previousNetwork[name] {
                if value.rx >= prev.rx { dRx = Double(value.rx - prev.rx) }
                if value.tx >= prev.tx { dTx = Double(value.tx - prev.tx) }
            }
            rxDelta += dRx
            txDelta += dTx
            if hadPrevious {
                perInterface.append(InterfaceStat(name: name, down: dRx, up: dTx))
            }
        }
        previousNetwork = current
        n.interfaces = Array(perInterface.sorted { ($0.down + $0.up) > ($1.down + $1.up) }.prefix(3))

        // Counters are absolute: only report a rate once a baseline exists.
        if hadPrevious {
            n.down = rxDelta
            n.up = txDelta
        }
        n.rxTotal = rxTotal
        n.txTotal = txTotal
        n.active = !current.isEmpty
        return n
    }

    private func primaryInterface() -> String {
        if let store = SCDynamicStoreCreate(nil, "Vitals" as CFString, nil, nil),
           let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let name = value["PrimaryInterface"] as? String {
            return name
        }
        return "en0"
    }

    private func networkDetails() -> (gateway: String, dns: String) {
        if let cached = cachedNetworkDetails, Date().timeIntervalSince(cached.at) < 30 {
            return (cached.gateway, cached.dns)
        }
        var gateway = "—"
        var dns = "—"
        if let store = SCDynamicStoreCreate(nil, "Vitals" as CFString, nil, nil) {
            if let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
               let router = value["Router"] as? String, !router.isEmpty {
                gateway = router
            }
            if let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any],
               let servers = value["ServerAddresses"] as? [String], !servers.isEmpty {
                dns = servers.prefix(2).joined(separator: "  ")
            }
        }
        cachedNetworkDetails = (gateway, dns, Date())
        return (gateway, dns)
    }

    private func ipAddress(of interface: String) -> String? {
        if let cached = cachedIP, Date().timeIntervalSince(cached.at) < 30 { return cached.value }
        var result: String?
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
            defer { freeifaddrs(first) }
            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let p = ptr {
                defer { ptr = p.pointee.ifa_next }
                let name = String(cString: p.pointee.ifa_name)
                guard name == interface, let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    result = String(cString: host)
                }
            }
        }
        if let result { cachedIP = (result, Date()) }
        return result
    }

    // MARK: Disk

    private func sampleDisk() -> DiskSample {
        var d = DiskSample()

        var read: UInt64 = 0
        var write: UInt64 = 0
        if let matching = IOServiceMatching("IOBlockStorageDriver") {
            var iterator: io_iterator_t = 0
            if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
                var service = IOIteratorNext(iterator)
                while service != 0 {
                    var properties: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let dict = properties?.takeRetainedValue() as? [String: Any],
                       let stats = dict["Statistics"] as? [String: Any] {
                        if let r = stats["Bytes (Read)"] as? NSNumber { read &+= r.uint64Value }
                        if let w = stats["Bytes (Write)"] as? NSNumber { write &+= w.uint64Value }
                    }
                    IOObjectRelease(service)
                    service = IOIteratorNext(iterator)
                }
                IOObjectRelease(iterator)
            }
        }

        if let prev = previousDisk {
            if read >= prev.read { d.read = Double(read - prev.read) }
            if write >= prev.write { d.write = Double(write - prev.write) }
        }
        previousDisk = (read, write)
        d.readTotal = read
        d.writeTotal = write

        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeIsBrowsableKey, .volumeIsLocalKey]
        if let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) {
            var volumes: [VolumeInfo] = []
            for url in urls {
                guard url.path != "/System/Volumes/Data" else { continue }
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                guard values.volumeIsBrowsable == true, values.volumeIsLocal == true else { continue }
                let total = Double(values.volumeTotalCapacity ?? 0)
                let free = Double(values.volumeAvailableCapacityForImportantUsage ?? 0)
                guard total > 0 else { continue }
                volumes.append(VolumeInfo(name: values.volumeName ?? url.lastPathComponent,
                                          used: max(0, total - free), total: total))
            }
            d.volumes = Array(volumes.sorted { $0.total > $1.total }.prefix(3))
        }
        return d
    }

    // MARK: Battery

    private func sampleBattery() -> BatterySample {
        var b = BatterySample()
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return b }

        for item in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any] else { continue }
            guard (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            b.present = true
            let current = Double(desc[kIOPSCurrentCapacityKey] as? Int ?? 0)
            let maxCapacity = Double(desc[kIOPSMaxCapacityKey] as? Int ?? 100)
            b.percent = maxCapacity > 0 ? current / maxCapacity * 100 : 0
            b.charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            b.pluggedIn = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            b.minutesLeft = desc[kIOPSTimeToEmptyKey] as? Int ?? 0
            if b.charging, let finish = desc[kIOPSTimeToFullChargeKey] as? Int, finish > 0 {
                b.minutesLeft = finish
            }
            if let capacity = desc[kIOPSCurrentCapacityKey] as? Int { b.capacity = Double(capacity) }
            break
        }

        guard b.present else { return b }

        // Detail that IOPS does not expose: cycles, health, temperature.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            var properties: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = properties?.takeRetainedValue() as? [String: Any] {
                if let cycles = dict["CycleCount"] as? Int { b.cycles = cycles }
                let design = (dict["DesignCapacity"] as? Int) ?? 0
                let nominal = (dict["NominalChargeCapacity"] as? Int) ?? (dict["AppleRawMaxCapacity"] as? Int) ?? 0
                if design > 0, nominal > 0 { b.health = min(1.2, Double(nominal) / Double(design)) }
                if let temp = dict["Temperature"] as? Int, temp > 0 { b.temperature = Double(temp) / 10 - 273.15 }
                if let millivolts = dict["Voltage"] as? Int { b.voltage = Double(millivolts) / 1000 }
                if let milliamps = dict["Amperage"] as? Int { b.amperage = Double(milliamps) / 1000 }
                b.designCapacity = Double(design)
            }
        }
        return b
    }

    // MARK: Processes

    private func sampleProcesses() -> [ProcessSample] {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastProcessDate)
        guard elapsed >= 0.2 else { return cachedProcesses }
        lastProcessDate = now

        var pids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return cachedProcesses }

        var results: [ProcessSample] = []
        results.reserveCapacity(Int(count))

        for index in 0..<Int(count) {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var rusage = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard ok == 0 else { continue }

            let cpuTime = rusage.ri_user_time + rusage.ri_system_time
            var percent: Double = 0
            var readRate: Double = 0
            var writeRate: Double = 0
            if let prev = previousProcessTicks[pid] {
                if cpuTime >= prev.cpu {
                    percent = Double(cpuTime - prev.cpu) / (elapsed * ticksPerSecond) * 100
                }
                if rusage.ri_diskio_bytesread >= prev.read {
                    readRate = Double(rusage.ri_diskio_bytesread - prev.read) / elapsed
                }
                if rusage.ri_diskio_byteswritten >= prev.written {
                    writeRate = Double(rusage.ri_diskio_byteswritten - prev.written) / elapsed
                }
            }
            previousProcessTicks[pid] = ProcessTicks(cpu: cpuTime,
                                                    read: rusage.ri_diskio_bytesread,
                                                    written: rusage.ri_diskio_byteswritten,
                                                    at: now.timeIntervalSince1970)

            var nameBuffer = [CChar](repeating: 0, count: 256)
            var name = "pid \(pid)"
            if proc_name(pid, &nameBuffer, 256) > 0 {
                name = String(cString: nameBuffer)
            } else if let path = processPath(pid) {
                name = (path as NSString).lastPathComponent
            }

            let memory = Double(rusage.ri_phys_footprint)
            if percent < 0.05, memory < 8 * 1024 * 1024, readRate + writeRate < 2048 { continue }
            results.append(ProcessSample(pid: pid, name: name,
                                         cpu: max(0, min(percent, 1600)),
                                         memory: memory,
                                         diskRead: readRate, diskWrite: writeRate))
        }

        // Forget processes that are gone.
        let live = Set(pids.prefix(Int(count)).filter { $0 > 0 })
        previousProcessTicks = previousProcessTicks.filter { live.contains($0.key) }
        cachedProcesses = results
        return results
    }

    private func processPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}
