import SwiftUI
import Combine

final class AppState: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var history = History()
    @Published var settings: Settings {
        didSet {
            settings.save()
            if oldValue.refreshInterval != settings.refreshInterval {
                scheduleTimer()
            }
            onSettingsChanged?()
        }
    }
    @Published var popoverOpen = false
    @Published private(set) var updateState: UpdateCheck.State = .idle

    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "vitals.sampling", qos: .utility)
    private var timer: Timer?
    private var ticks = 0
    private var inFlight = false
    private var inFlightUpdate = false

    /// Called after every published snapshot, on the main thread.
    var onSnapshot: (() -> Void)?
    var onSettingsChanged: (() -> Void)?

    var sensorsAvailable: Bool { snapshot.sensors.available }
    var batteryPresent: Bool { snapshot.battery.present }
    var machineLabel: String { snapshot.machine.isEmpty ? "Mac" : snapshot.machine }
    var chipLabel: String { snapshot.chip.isEmpty ? "Mac" : snapshot.chip }

    init(settings: Settings = .load()) {
        self.settings = settings
    }

    func start() {
        scheduleTimer()
        tick()
        autoCheckForUpdates()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refreshNow() {
        tick()
    }

    /// Test hook for the offscreen previews: swap in a mutated snapshot
    /// (e.g. extreme values) without publishing through the sampler.
    func previewSwapSnapshot(_ body: (inout Snapshot) -> Void) {
        var copy = snapshot
        body(&copy)
        snapshot = copy
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let interval = max(0.5, settings.refreshInterval)
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard !inFlight else { return }
        inFlight = true
        ticks += 1
        let wantsProcesses = settings.sampleProcesses && (popoverOpen || ticks % 3 == 1)
        queue.async { [weak self] in
            guard let self else { return }
            let snap = self.sampler.sample(includeProcesses: wantsProcesses)
            DispatchQueue.main.async {
                self.snapshot = snap
                self.history.feed(snap)
                self.inFlight = false
                self.onSnapshot?()
            }
        }
    }

    // MARK: Auto-update

    private let lastUpdateCheckKey = "vitals.lastUpdateCheck"

    /// Silent daily check on launch; failures stay invisible.
    func autoCheckForUpdates() {
        let last = UserDefaults.standard.object(forKey: lastUpdateCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        performUpdateCheck()
    }

    func checkForUpdates() {
        performUpdateCheck()
    }

    private func performUpdateCheck() {
        guard !inFlightUpdate else { return }
        inFlightUpdate = true
        updateState = .checking
        UpdateCheck.fetchManifest { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlightUpdate = false
                UserDefaults.standard.set(Date(), forKey: self.lastUpdateCheckKey)
                switch result {
                case .success(let manifest):
                    self.updateState = UpdateCheck.isNewer(manifest.version, than: UpdateCheck.currentVersion)
                        ? .available(manifest) : .upToDate
                case .failure(let error):
                    self.updateState = .error("检查失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// Self-test hook: inject an available update without a version compare.
    func debugInjectAvailableUpdate(_ manifest: UpdateManifest) {
        updateState = .available(manifest)
    }

    func installAvailableUpdate() {
        guard case .available(let manifest) = updateState else { return }
        updateState = .downloading
        queue.async { [weak self] in
            UpdateCheck.downloadAndVerify(manifest) { result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .failure(let error):
                        self.updateState = .error("下载失败：\(error.localizedDescription)")
                    case .success(let zip):
                        self.updateState = .installing
                        DispatchQueue.global(qos: .userInitiated).async {
                            UpdateCheck.install(zipURL: zip, expectedVersion: manifest.version) { installResult in
                                DispatchQueue.main.async {
                                    if case .failure(let error) = installResult {
                                        self.updateState = .error("安装失败：\(error.localizedDescription)")
                                    }
                                    // Success: the detached relaunch script takes over.
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Preview data (used by --preview renders)

    static func preview(module: ModuleID = .cpu) -> AppState {
        let state = AppState(settings: Settings())
        state.seedPreview()
        return state
    }

    func seedPreview() {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0xFFFF) / 65535.0
        }
        var cpuHist: [Double] = []
        var memHist: [Double] = []
        var downHist: [Double] = []
        var upHist: [Double] = []
        var readHist: [Double] = []
        var writeHist: [Double] = []
        var tempHist: [Double] = []
        for i in 0..<History.limit {
            let phase = Double(i) / 9.0
            cpuHist.append(max(2, 16 + sin(phase) * 9 + sin(phase * 2.7) * 5 + rnd() * 6))
            memHist.append(51 + sin(Double(i) / 22) * 2.2 + rnd() * 0.5)
            downHist.append(max(0, 900_000 + sin(phase * 0.7) * 700_000 + rnd() * 380_000))
            upHist.append(max(0, 62_000 + sin(phase * 1.1) * 40_000 + rnd() * 26_000))
            readHist.append(max(0, 2_400_000 + sin(phase * 0.6) * 2_100_000 + rnd() * 900_000))
            writeHist.append(max(0, 640_000 + sin(phase * 0.9) * 520_000 + rnd() * 300_000))
            tempHist.append(56 + sin(phase * 0.4) * 5 + rnd() * 1.6)
        }

        var s = Snapshot()
        s.timestamp = Date()
        s.uptime = 3 * 86400 + 6 * 3600 + 12 * 60
        s.machine = "Mac16,10"
        s.chip = "Apple M4"

        s.cpu.usage = cpuHist.last ?? 0
        s.cpu.user = 12.6
        s.cpu.system = 8.2
        s.cpu.load1 = 1.82
        s.cpu.load5 = 1.44
        s.cpu.load15 = 1.31
        s.cpu.coreCount = 10
        s.cpu.perfCores = 4
        s.cpu.effCores = 6
        s.cpu.cores = [38, 21, 64, 12, 8, 24, 17, 9, 14, 6].map { Double($0) }

        s.memory.total = 24 * 1_073_741_824
        s.memory.used = 12.4 * 1_073_741_824
        s.memory.wired = 3.1 * 1_073_741_824
        s.memory.app = 7.6 * 1_073_741_824
        s.memory.compressed = 1.7 * 1_073_741_824
        s.memory.cached = 7.9 * 1_073_741_824
        s.memory.free = 3.7 * 1_073_741_824
        s.memory.swapTotal = 2 * 1_073_741_824
        s.memory.swapUsed = 0.42 * 1_073_741_824
        s.memory.pressure = 1

        s.network.down = downHist.last ?? 0
        s.network.up = upHist.last ?? 0
        s.network.interface = "en0"
        s.network.ip = "192.168.31.42"
        s.network.gateway = "192.168.31.1"
        s.network.dns = "223.5.5.5  1.1.1.1"
        s.network.interfaces = [
            InterfaceStat(name: "en0", down: downHist.last ?? 0, up: upHist.last ?? 0),
            InterfaceStat(name: "en1", down: 24_000, up: 8_000),
            InterfaceStat(name: "utun4", down: 2_400, up: 1_100)
        ]
        s.network.rxTotal = 41_382_991_872
        s.network.txTotal = 17_015_101_440
        s.network.active = true

        s.disk.read = readHist.last ?? 0
        s.disk.write = writeHist.last ?? 0
        s.disk.readTotal = 316_541_562_880
        s.disk.writeTotal = 106_345_496_576
        s.disk.volumes = [
            VolumeInfo(name: "Macintosh HD", used: 412 * 1_073_741_824, total: 994 * 1_073_741_824),
            VolumeInfo(name: "Backup", used: 610 * 1_073_741_824, total: 2_000 * 1_073_741_824)
        ]

        s.sensors.available = true
        s.sensors.cpuTemp = 62.4
        s.sensors.pTemp = 62.4
        s.sensors.eTemp = 54.1
        s.sensors.gpuTemp = 57.2
        s.sensors.ssdTemp = 42.9
        s.sensors.power = 12.3
        s.sensors.fans = [FanInfo(name: "风扇", rpm: 1001, minRPM: 1000, maxRPM: 4900)]

        s.battery.present = true
        s.battery.percent = 64
        s.battery.charging = false
        s.battery.pluggedIn = false
        s.battery.minutesLeft = 314
        s.battery.cycles = 92
        s.battery.health = 0.93
        s.battery.temperature = 30.2
        s.battery.capacity = 64
        s.battery.voltage = 12.31
        s.battery.amperage = -0.86
        s.battery.designCapacity = 5200

        let named: [(String, Int32, Double, Double, Double, Double)] = [
            ("Xcode", 1204, 42.6, 3.42, 1_800_000, 2_400_000),
            ("WindowServer", 189, 18.4, 1.28, 0, 120_000),
            ("Safari", 2210, 9.2, 2.61, 240_000, 40_000),
            ("kernel_task", 0, 8.1, 1.94, 320_000, 480_000),
            ("Vitals", 8891, 1.4, 0.09, 0, 0),
            ("mds_stores", 312, 1.1, 0.22, 440_000, 60_000),
            ("Terminal", 6402, 0.8, 0.31, 0, 0),
            ("Photos", 3411, 0.3, 0.84, 120_000, 0)
        ]
        s.processes = named.map {
            ProcessSample(pid: $0.1, name: $0.0, cpu: $0.2,
                          memory: $0.3 * 1_073_741_824,
                          diskRead: $0.4, diskWrite: $0.5)
        }
        s.memProcesses = s.processes.sorted { $0.memory > $1.memory }
        s.diskProcesses = s.processes.sorted { ($0.diskRead + $0.diskWrite) > ($1.diskRead + $1.diskWrite) }

        snapshot = s
        var h = History()
        h.cpu = cpuHist
        h.memory = memHist
        h.down = downHist
        h.up = upHist
        h.read = readHist
        h.write = writeHist
        h.temp = tempHist
        h.power = tempHist.map { 11 + ($0 - 56) * 0.6 }
        history = h
    }
}
