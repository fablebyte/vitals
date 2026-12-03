import SwiftUI

// MARK: - Shared atoms

struct BigReadout: View {
    var value: String
    var unit: String
    var accent: Color
    var caption: String
    var size: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(Typ.readout(size))
                    .foregroundStyle(Pal.textPrimary)
                Text(unit)
                    .font(Typ.mono(11, .medium))
                    .foregroundStyle(accent)
                    .padding(.bottom, 4)
            }
            Text(caption)
                .font(Typ.sans(10))
                .foregroundStyle(Pal.textTertiary)
        }
    }
}

struct MicroStat: View {
    var label: String
    var value: String
    var body: some View {
        HStack(spacing: 5) {
            Text(label).font(Typ.sans(9.5)).foregroundStyle(Pal.textTertiary)
            Text(value).font(Typ.mono(9.5, .medium)).foregroundStyle(Pal.textSecondary)
        }
    }
}

struct StatLine: View {
    var label: String
    var value: String
    var accent: Color? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(Typ.sans(10.5))
                .foregroundStyle(Pal.textTertiary)
            Spacer(minLength: 6)
            Text(value)
                .font(Typ.mono(10.5, .medium))
                .foregroundStyle(accent ?? Pal.textSecondary)
                .lineLimit(1)
        }
    }
}

struct StatusChip: View {
    var text: String
    var color: Color
    var body: some View {
        Text(text)
            .font(Typ.sans(9.5, .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.12)))
    }
}

struct StatColumns: View {
    var items: [(String, String)]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.0)
                        .font(Typ.sans(9))
                        .foregroundStyle(Pal.textTertiary)
                    Text(item.1)
                        .font(Typ.mono(11, .medium))
                        .foregroundStyle(Pal.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct InterfaceRow: View {
    var stat: InterfaceStat
    var isPrimary: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isPrimary ? Pal.down : Pal.textFaint)
                .frame(width: 4, height: 4)
            Text(stat.name)
                .font(Typ.mono(10.5, .medium))
                .foregroundStyle(Pal.textSecondary)
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                Text("↓\(Fmt.rate(stat.down).0) \(Fmt.rate(stat.down).1)")
                    .foregroundStyle(Pal.down.opacity(0.9))
                Text("↑\(Fmt.rate(stat.up).0) \(Fmt.rate(stat.up).1)")
                    .foregroundStyle(Pal.up.opacity(0.9))
            }
            .font(Typ.mono(9.5))
        }
    }
}

private func avg(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    return values.reduce(0, +) / Double(values.count)
}

private func percentLabel(_ value: Double) -> String {
    String(format: "%.0f%%", value)
}

// MARK: - Dispatcher

struct ModuleView: View {
    @ObservedObject var state: AppState
    var module: ModuleID

    var body: some View {
        switch module {
        case .cpu: CPUModule(state: state)
        case .memory: MemoryModule(state: state)
        case .network: NetworkModule(state: state)
        case .disk: DiskModule(state: state)
        case .sensors: SensorsModule(state: state)
        case .battery: BatteryModule(state: state)
        }
    }
}

// MARK: - CPU

struct CPUModule: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                BigReadout(value: Fmt.pct(state.snapshot.cpu.usage),
                           unit: "%",
                           accent: Pal.cpu,
                           caption: "总占用")
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    MicroStat(label: "峰值", value: Fmt.pct(state.history.cpu.max() ?? 0) + "%")
                    MicroStat(label: "均值", value: Fmt.pct(avg(state.history.cpu)) + "%")
                }
            }

            VStack(spacing: 5) {
                TraceChart(series: [TraceSeries(values: state.history.cpu, color: Pal.cpu)],
                           ceilingCap: 100, height: 72, ceilingLabel: percentLabel)
                TimeRuler()
            }

            SectionLabel(text: "核心负载",
                         trailing: "\(state.snapshot.cpu.perfCores)P + \(state.snapshot.cpu.effCores)E")

            CoreGrid(cores: state.snapshot.cpu.cores,
                     perfCores: state.snapshot.cpu.perfCores)

            StatColumns(items: [
                ("用户", Fmt.pct(state.snapshot.cpu.user) + "%"),
                ("系统", Fmt.pct(state.snapshot.cpu.system) + "%"),
                ("负载 1/5/15", String(format: "%.2f / %.2f / %.2f",
                                      state.snapshot.cpu.load1,
                                      state.snapshot.cpu.load5,
                                      state.snapshot.cpu.load15))
            ])

            Hairline()

            ProcessTable(rows: state.snapshot.processes, mode: .cpu, limit: 5)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Memory

struct MemoryModule: View {
    @ObservedObject var state: AppState

    private var memory: MemorySample { state.snapshot.memory }

    private var band: (baseline: Double, ceiling: Double) {
        let values = state.history.memory
        let low = values.min() ?? 0
        let high = values.max() ?? 100
        let baseline = max(0, floor(low - 4))
        var ceiling = min(100, ceil(high + 4))
        if ceiling - baseline < 12 { ceiling = min(100, baseline + 12) }
        return (baseline, ceiling)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                BigReadout(value: Fmt.pct(memory.usedRatio * 100),
                           unit: "%",
                           accent: Pal.memory,
                           caption: "已用 \(Fmt.gb(memory.used)) / \(Fmt.gb(memory.total))")
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    StatusChip(text: "压力 \(memory.pressureText)", color: memory.pressureColor)
                    MicroStat(label: "交换", value: Fmt.bytes(memory.swapUsed))
                }
            }

            SegmentedBar(segments: [
                (memory.wired, Pal.memory, "联动"),
                (memory.app, Color(hex: 0x2FA37F), "应用"),
                (memory.compressed, Pal.battery, "压缩"),
                (max(0, memory.cached), Pal.idle.opacity(0.5), "可回收")
            ], total: max(memory.total, 1), height: 9)

            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 6) {
                    LegendDot(color: Pal.memory, label: "联动内存", value: Fmt.bytes(memory.wired))
                    LegendDot(color: Color(hex: 0x2FA37F), label: "应用内存", value: Fmt.bytes(memory.app))
                }
                VStack(spacing: 6) {
                    LegendDot(color: Pal.battery, label: "已压缩", value: Fmt.bytes(memory.compressed))
                    LegendDot(color: Pal.idle.opacity(0.5), label: "可回收", value: Fmt.bytes(memory.cached))
                }
            }

            VStack(spacing: 5) {
                TraceChart(series: [TraceSeries(values: state.history.memory, color: Pal.memory)],
                           fixedMax: band.ceiling, height: 74, baseline: band.baseline,
                           ceilingLabel: percentLabel)
                TimeRuler()
            }

            StatColumns(items: [
                ("空闲", Fmt.bytes(memory.free)),
                ("交换空间", "\(Fmt.bytes(memory.swapUsed)) / \(Fmt.bytes(memory.swapTotal))")
            ])

            Hairline()

            ProcessTable(rows: state.snapshot.memProcesses, mode: .memory, limit: 6)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Network

struct NetworkModule: View {
    @ObservedObject var state: AppState

    private var net: NetworkSample { state.snapshot.network }
    private var down: (String, String) { Fmt.rate(net.down) }
    private var up: (String, String) { Fmt.rate(net.up) }

    private var currentMax: String {
        let peak = state.history.down.max() ?? 0
        let ceiling = TraceChart.niceCeiling(max(peak * 1.22, 0.001))
        let rate = Fmt.rate(ceiling)
        return rate.0 + " " + rate.1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("↓").font(Typ.mono(14, .semibold)).foregroundStyle(Pal.down)
                        Text(down.0).font(Typ.readout(32)).foregroundStyle(Pal.textPrimary)
                        Text(down.1).font(Typ.mono(10, .medium)).foregroundStyle(Pal.down)
                            .padding(.bottom, 3)
                    }
                    Text("下载").font(Typ.sans(10)).foregroundStyle(Pal.textTertiary)
                }
                Spacer(minLength: 10)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("↑").font(Typ.mono(14, .semibold)).foregroundStyle(Pal.up)
                        Text(up.0).font(Typ.readout(32)).foregroundStyle(Pal.textPrimary)
                        Text(up.1).font(Typ.mono(10, .medium)).foregroundStyle(Pal.up)
                            .padding(.bottom, 3)
                    }
                    Text("上传").font(Typ.sans(10)).foregroundStyle(Pal.textTertiary)
                }
                Spacer(minLength: 0)
            }

            VStack(spacing: 5) {
                TraceChart(series: [
                    TraceSeries(values: state.history.down, color: Pal.down),
                    TraceSeries(values: state.history.up, color: Pal.up, filled: false, lineWidth: 1.2)
                ], height: 132, ceilingLabel: { _ in self.currentMax })
                TimeRuler()
            }

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(Pal.down).frame(width: 4, height: 4)
                    Text("下载").font(Typ.sans(9)).foregroundStyle(Pal.textTertiary)
                }
                HStack(spacing: 5) {
                    Circle().fill(Pal.up).frame(width: 4, height: 4)
                    Text("上传").font(Typ.sans(9)).foregroundStyle(Pal.textTertiary)
                }
                Spacer()
                MicroStat(label: "60 秒峰值",
                          value: Fmt.rate(state.history.down.max() ?? 0).0 + " " + Fmt.rate(state.history.down.max() ?? 0).1)
            }

            VStack(spacing: 7) {
                StatLine(label: "主接口", value: "\(net.interface) · \(net.ip)")
                StatLine(label: "网关", value: net.gateway)
                StatLine(label: "DNS", value: net.dns)
            }

            Hairline()

            VStack(alignment: .leading, spacing: 7) {
                SectionLabel(text: "活跃接口", trailing: "\(net.interfaces.count) 个")
                ForEach(net.interfaces) { stat in
                    InterfaceRow(stat: stat, isPrimary: stat.name == net.interface)
                }
                if net.interfaces.isEmpty {
                    Text("没有活跃的网络接口")
                        .font(Typ.sans(10))
                        .foregroundStyle(Pal.textTertiary)
                }
            }

            Hairline()

            StatColumns(items: [
                ("本次开机 下载", Fmt.bytes(Double(net.rxTotal))),
                ("本次开机 上传", Fmt.bytes(Double(net.txTotal)))
            ])
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Disk

struct DiskModule: View {
    @ObservedObject var state: AppState

    private var disk: DiskSample { state.snapshot.disk }
    private var read: (String, String) { Fmt.rate(disk.read) }
    private var write: (String, String) { Fmt.rate(disk.write) }

    private var currentMax: String {
        let peak = state.history.read.max() ?? 0
        let ceiling = TraceChart.niceCeiling(max(peak * 1.22, 0.001))
        let rate = Fmt.rate(ceiling)
        return rate.0 + " " + rate.1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("读").font(Typ.sans(12, .semibold)).foregroundStyle(Pal.disk)
                        Text(read.0).font(Typ.readout(32)).foregroundStyle(Pal.textPrimary)
                        Text(read.1).font(Typ.mono(10, .medium)).foregroundStyle(Pal.disk)
                            .padding(.bottom, 3)
                    }
                    Text("磁盘读取").font(Typ.sans(10)).foregroundStyle(Pal.textTertiary)
                }
                Spacer(minLength: 10)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text("写").font(Typ.sans(12, .semibold)).foregroundStyle(Pal.up)
                        Text(write.0).font(Typ.readout(32)).foregroundStyle(Pal.textPrimary)
                        Text(write.1).font(Typ.mono(10, .medium)).foregroundStyle(Pal.up)
                            .padding(.bottom, 3)
                    }
                    Text("磁盘写入").font(Typ.sans(10)).foregroundStyle(Pal.textTertiary)
                }
                Spacer(minLength: 0)
            }

            VStack(spacing: 5) {
                TraceChart(series: [
                    TraceSeries(values: state.history.read, color: Pal.disk),
                    TraceSeries(values: state.history.write, color: Pal.up, filled: false, lineWidth: 1.2)
                ], height: 108, ceilingLabel: { _ in self.currentMax })
                TimeRuler()
            }

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(Pal.disk).frame(width: 4, height: 4)
                    Text("读取").font(Typ.sans(9)).foregroundStyle(Pal.textTertiary)
                }
                HStack(spacing: 5) {
                    Circle().fill(Pal.up).frame(width: 4, height: 4)
                    Text("写入").font(Typ.sans(9)).foregroundStyle(Pal.textTertiary)
                }
                Spacer()
                MicroStat(label: "60 秒峰值",
                          value: Fmt.rate(state.history.read.max() ?? 0).0 + " " + Fmt.rate(state.history.read.max() ?? 0).1)
            }

            VStack(alignment: .leading, spacing: 9) {
                SectionLabel(text: "卷", trailing: "\(disk.volumes.count) 个本地卷")
                ForEach(disk.volumes) { volume in
                    VolumeRow(volume: volume)
                }
                if disk.volumes.isEmpty {
                    Text("没有可显示的本地卷")
                        .font(Typ.sans(10.5))
                        .foregroundStyle(Pal.textTertiary)
                }
            }

            Hairline()

            ProcessTable(rows: state.snapshot.diskProcesses, mode: .disk, limit: 4)

            StatColumns(items: [
                ("累计读取", Fmt.bytes(Double(disk.readTotal))),
                ("累计写入", Fmt.bytes(Double(disk.writeTotal)))
            ])
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Sensors

struct SensorsModule: View {
    @ObservedObject var state: AppState

    private var sensors: SensorsSample { state.snapshot.sensors }

    private var tempCeiling: Double {
        let peak = max(state.history.temp.max() ?? 0, sensors.cpuTemp)
        return max(80, ceil((peak + 6) / 10) * 10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sensors.available {
                HStack(alignment: .bottom) {
                    BigReadout(value: String(format: "%.1f", sensors.cpuTemp),
                               unit: "°C",
                               accent: Pal.temp,
                               caption: "CPU 温度 · 最高核心")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        MicroStat(label: "峰值", value: String(format: "%.1f°", state.history.temp.max() ?? 0))
                        MicroStat(label: "均值", value: String(format: "%.1f°", avg(state.history.temp)))
                    }
                }

                VStack(spacing: 5) {
                    TraceChart(series: [TraceSeries(values: state.history.temp, color: Pal.temp)],
                               fixedMax: tempCeiling, height: 64, baseline: 30,
                               ceilingLabel: { String(format: "%.0f°", $0) })
                    TimeRuler()
                }

                VStack(spacing: 9) {
                    temperatureRow(label: "性能核 P", value: sensors.pTemp, color: Pal.temp)
                    temperatureRow(label: "能效核 E", value: sensors.eTemp, color: Pal.cpu)
                    temperatureRow(label: "图形处理器", value: sensors.gpuTemp, color: Color(hex: 0x6FB7FF))
                    temperatureRow(label: "固态硬盘", value: sensors.ssdTemp, color: Pal.disk)
                }

                Hairline()

                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(text: sensors.fans.first?.name ?? "风扇")
                        if let fan = sensors.fans.first {
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text(String(format: "%.0f", fan.rpm))
                                    .font(Typ.mono(17, .medium))
                                    .foregroundStyle(Pal.textPrimary)
                                Text("RPM")
                                    .font(Typ.mono(9))
                                    .foregroundStyle(Pal.textTertiary)
                            }
                            Meter(value: fan.rpm, range: 0...max(fan.maxRPM, 1),
                                  color: Pal.memory, height: 4, marks: [fan.minRPM])
                            HStack {
                                Text("怠速 \(String(format: "%.0f", fan.minRPM))")
                                    .font(Typ.mono(8))
                                    .foregroundStyle(Pal.textFaint)
                                Spacer()
                                Text("最高 \(String(format: "%.0f", fan.maxRPM))")
                                    .font(Typ.mono(8))
                                    .foregroundStyle(Pal.textFaint)
                            }
                        } else {
                            Text("无风扇读数").font(Typ.sans(10)).foregroundStyle(Pal.textTertiary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(text: "整机功耗")
                        HStack(alignment: .lastTextBaseline, spacing: 4) {
                            Text(sensors.power > 0 ? String(format: "%.1f", sensors.power) : "—")
                                .font(Typ.mono(17, .medium))
                                .foregroundStyle(Pal.textPrimary)
                            Text("W").font(Typ.mono(9)).foregroundStyle(Pal.textTertiary)
                        }
                        Text("SMC PSTR")
                            .font(Typ.mono(8))
                            .foregroundStyle(Pal.textFaint)
                    }
                    .frame(width: 104, alignment: .leading)
                }

                Hairline()

                SectionLabel(text: "功耗走势 · 最近 60 秒",
                             trailing: String(format: "峰值 %.1f W", state.history.power.max() ?? 0))
                TraceChart(series: [TraceSeries(values: state.history.power, color: Pal.power)],
                           height: 46, ceilingLabel: { String(format: "%.0f W", $0) })
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("此 Mac 未开放 SMC 传感器")
                        .font(Typ.sans(12, .medium))
                        .foregroundStyle(Pal.textPrimary)
                    Text("温度与风扇需要直接读取 AppleSMC。部分机型会拒绝访问，其余指标不受影响。")
                        .font(Typ.sans(10.5))
                        .foregroundStyle(Pal.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func temperatureRow(label: String, value: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(Typ.sans(10.5)).foregroundStyle(Pal.textTertiary)
                Spacer()
                Text(value > 0 ? String(format: "%.1f°C", value) : "—")
                    .font(Typ.mono(11, .medium))
                    .foregroundStyle(Pal.textPrimary)
            }
            Meter(value: value, range: 25...105, color: color, height: 4)
        }
    }
}

// MARK: - Battery

struct BatteryModule: View {
    @ObservedObject var state: AppState

    private var battery: BatterySample { state.snapshot.battery }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if battery.present {
                HStack(alignment: .bottom) {
                    BigReadout(value: String(format: "%.0f", battery.percent),
                               unit: "%",
                               accent: Pal.battery,
                               caption: battery.charging ? "正在充电" : (battery.pluggedIn ? "已接通电源" : "使用电池"))
                    Spacer()
                    StatusChip(text: battery.charging ? "充电中" : (battery.pluggedIn ? "外接电源" : "放电"),
                               color: battery.charging ? Pal.battery : Pal.cpu)
                }

                SegmentedBar(segments: [(battery.percent, Pal.battery, "电量")], total: 100, height: 7)

                if battery.minutesLeft > 0 {
                    StatLine(label: battery.charging ? "充满还需" : "预计可用",
                             value: Fmt.minutes(battery.minutesLeft))
                }

                Hairline()

                if battery.health > 0 {
                    VStack(spacing: 5) {
                        HStack {
                            Text("电池健康").font(Typ.sans(10.5)).foregroundStyle(Pal.textTertiary)
                            Spacer()
                            Text(String(format: "%.0f%%", battery.health * 100))
                                .font(Typ.mono(10.5, .medium))
                                .foregroundStyle(battery.health > 0.8 ? Pal.memory : Pal.cpu)
                        }
                        Meter(value: battery.health, range: 0...1,
                              color: battery.health > 0.8 ? Pal.memory : Pal.cpu, height: 5)
                    }
                }

                StatColumns(items: [
                    ("循环次数", "\(battery.cycles) 次"),
                    ("电池温度", battery.temperature > 0 ? String(format: "%.1f°C", battery.temperature) : "—"),
                    ("当前容量", battery.capacity > 0 ? "\(Int(battery.capacity))%" : "—")
                ])

                Hairline()

                VStack(spacing: 7) {
                    if battery.voltage > 0 {
                        StatLine(label: "电压", value: String(format: "%.2f V", battery.voltage))
                    }
                    if battery.amperage != 0 {
                        StatLine(label: battery.amperage < 0 ? "放电电流" : "充电电流",
                                 value: String(format: "%+.2f A", battery.amperage))
                    }
                    if battery.designCapacity > 0 {
                        StatLine(label: "设计容量", value: "\(Int(battery.designCapacity)) mAh")
                    }
                }

                Hairline()

                Text("读数来自 IOPowerSources 与 AppleSmartBattery；健康度为标称容量与设计容量之比。")
                    .font(Typ.sans(9.5))
                    .foregroundStyle(Pal.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("这台 Mac 使用外接电源")
                        .font(Typ.sans(12, .medium))
                        .foregroundStyle(Pal.textPrimary)
                    Text("没有检测到内置电池，因此无需显示电量信息。该标签页会在笔记本上自动出现。")
                        .font(Typ.sans(10.5))
                        .foregroundStyle(Pal.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
