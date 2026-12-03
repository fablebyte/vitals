import SwiftUI

// MARK: - Modules

enum ModuleID: String, CaseIterable, Identifiable, Codable {
    case cpu, memory, network, disk, sensors, battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "处理器"
        case .memory: return "内存"
        case .network: return "网络"
        case .disk: return "磁盘"
        case .sensors: return "传感器"
        case .battery: return "电池"
        }
    }

    /// Latin tag used in the menu bar, where every pixel is contested.
    var tag: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "MEM"
        case .network: return "NET"
        case .disk: return "DSK"
        case .sensors: return "TMP"
        case .battery: return "BAT"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .sensors: return "thermometer.medium"
        case .battery: return "battery.75"
        }
    }

    var accent: Color {
        switch self {
        case .cpu: return Pal.cpu
        case .memory: return Pal.memory
        case .network: return Pal.down
        case .disk: return Pal.disk
        case .sensors: return Pal.temp
        case .battery: return Pal.battery
        }
    }
}

// MARK: - Samples

struct CPUSample {
    var usage: Double = 0
    var user: Double = 0
    var system: Double = 0
    var cores: [Double] = []
    var load1: Double = 0, load5: Double = 0, load15: Double = 0
    var coreCount: Int = 0
    var perfCores: Int = 0
    var effCores: Int = 0
}

struct MemorySample {
    var total: Double = 0
    var used: Double = 0          // app + wired + compressed
    var wired: Double = 0
    var app: Double = 0
    var compressed: Double = 0
    var cached: Double = 0        // inactive + purgeable, reclaimable
    var free: Double = 0
    var swapUsed: Double = 0
    var swapTotal: Double = 0
    var pressure: Int = 1         // 1 normal, 2 warning, 4 critical
    var usedRatio: Double { total > 0 ? used / total : 0 }
    var pressureText: String {
        switch pressure {
        case 4: return "紧张"
        case 2: return "偏高"
        default: return "正常"
        }
    }
    var pressureColor: Color {
        switch pressure {
        case 4: return Pal.temp
        case 2: return Pal.cpu
        default: return Pal.memory
        }
    }
}

struct InterfaceStat: Identifiable {
    var id: String { name }
    var name: String
    var down: Double
    var up: Double
}

struct NetworkSample {
    var down: Double = 0
    var up: Double = 0
    var interface: String = "—"
    var ip: String = "—"
    var gateway: String = "—"
    var dns: String = "—"
    var rxTotal: UInt64 = 0
    var txTotal: UInt64 = 0
    var active: Bool = false
    var interfaces: [InterfaceStat] = []
}

struct VolumeInfo: Identifiable {
    var id: String { name }
    var name: String = ""
    var used: Double = 0
    var total: Double = 0
    var ratio: Double { total > 0 ? used / total : 0 }
}

struct DiskSample {
    var read: Double = 0
    var write: Double = 0
    var readTotal: UInt64 = 0
    var writeTotal: UInt64 = 0
    var volumes: [VolumeInfo] = []
}

struct FanInfo: Identifiable {
    var id: String { name }
    var name: String
    var rpm: Double
    var minRPM: Double
    var maxRPM: Double
}

struct SensorsSample {
    var available: Bool = false
    var cpuTemp: Double = 0
    var pTemp: Double = 0
    var eTemp: Double = 0
    var gpuTemp: Double = 0
    var ssdTemp: Double = 0
    var power: Double = 0
    var fans: [FanInfo] = []
}

struct BatterySample {
    var present: Bool = false
    var percent: Double = 0
    var charging: Bool = false
    var pluggedIn: Bool = false
    var minutesLeft: Int = 0
    var cycles: Int = 0
    var health: Double = 0        // 0...1
    var temperature: Double = 0
    var capacity: Double = 0
    var voltage: Double = 0
    var amperage: Double = 0
    var designCapacity: Double = 0
}

struct ProcessSample: Identifiable {
    var id: Int32 { pid }
    var pid: Int32
    var name: String
    var cpu: Double        // percent of a single core
    var memory: Double     // resident footprint, bytes
    var diskRead: Double = 0
    var diskWrite: Double = 0
}

struct Snapshot {
    var cpu = CPUSample()
    var memory = MemorySample()
    var network = NetworkSample()
    var disk = DiskSample()
    var sensors = SensorsSample()
    var battery = BatterySample()
    var processes: [ProcessSample] = []
    var memProcesses: [ProcessSample] = []
    var diskProcesses: [ProcessSample] = []
    var uptime: TimeInterval = 0
    var timestamp = Date()
    var machine: String = ""
    var chip: String = ""
}

// MARK: - History ring buffers

struct History {
    static let limit = 60
    var cpu: [Double] = []
    var memory: [Double] = []
    var down: [Double] = []
    var up: [Double] = []
    var read: [Double] = []
    var write: [Double] = []
    var temp: [Double] = []
    var power: [Double] = []

    mutating func push(_ value: Double, into keyPath: WritableKeyPath<History, [Double]>) {
        var arr = self[keyPath: keyPath]
        arr.append(value.isFinite ? value : 0)
        if arr.count > History.limit { arr.removeFirst(arr.count - History.limit) }
        self[keyPath: keyPath] = arr
    }

    mutating func feed(_ s: Snapshot) {
        push(s.cpu.usage, into: \.cpu)
        push(s.memory.usedRatio * 100, into: \.memory)
        push(s.network.down, into: \.down)
        push(s.network.up, into: \.up)
        push(s.disk.read, into: \.read)
        push(s.disk.write, into: \.write)
        if s.sensors.available { push(s.sensors.cpuTemp, into: \.temp) }
        if s.sensors.power > 0 { push(s.sensors.power, into: \.power) }
    }
}

// MARK: - Settings

struct Settings {
    var menuModules: [ModuleID] = [.cpu, .memory, .network]
    var showSparks: Bool = true
    var showLabels: Bool = true
    var refreshInterval: Double = 1.0
    var sampleProcesses: Bool = true
    var launchAtLogin: Bool = false

    static let key = "vitals.settings.v1"

    static func load() -> Settings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Settings.key)
        }
    }
}

extension Settings: Codable {}
