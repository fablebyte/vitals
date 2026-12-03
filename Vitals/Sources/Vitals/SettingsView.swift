import SwiftUI
import AppKit

struct MiniSwitch: View {
    var isOn: Bool
    var tint: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? tint.opacity(0.9) : Color.black.opacity(0.14))
                    .frame(width: 30, height: 17)
                Circle()
                    .fill(isOn ? Color.white : Color.white.opacity(0.72))
                    .frame(width: 13, height: 13)
                    .padding(.horizontal, 2)
            }
            .animation(.easeOut(duration: 0.15), value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SegmentPicker: View {
    var options: [(label: String, value: Double)]
    var selection: Double
    var onSelect: (Double) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = abs(option.value - selection) < 0.01
                Button { onSelect(option.value) } label: {
                    Text(option.label)
                        .font(Typ.sans(10.5, on ? .semibold : .regular))
                        .foregroundStyle(on ? Pal.textPrimary : Pal.textTertiary)
                        .frame(width: 52, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5)
                            .fill(on ? Color.black.opacity(0.09) : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.05)))
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState

    private var togglableModules: [ModuleID] {
        ModuleID.allCases.filter { $0 != .battery || state.batteryPresent }
    }

    /// Settings rows mirror the menu bar: enabled modules in display order,
    /// then the ones that are off.
    private var orderedRows: [ModuleID] {
        let shown = state.settings.menuModules.filter { togglableModules.contains($0) }
        let rest = togglableModules.filter { !state.settings.menuModules.contains($0) }
        return shown + rest
    }

    private func moduleBinding(_ module: ModuleID) -> Binding<Bool> {
        Binding(
            get: { state.settings.menuModules.contains(module) },
            set: { enabled in
                var current = state.settings.menuModules
                if enabled {
                    if !current.contains(module) { current.append(module) }
                } else {
                    // Keep at least one metric in the menu bar.
                    guard current.count > 1 else { return }
                    current.removeAll { $0 == module }
                }
                state.settings.menuModules = current
            }
        )
    }

    private func moveModule(_ module: ModuleID, offset: Int) {
        var current = state.settings.menuModules
        guard let index = current.firstIndex(of: module) else { return }
        let target = index + offset
        guard current.indices.contains(target) else { return }
        current.remove(at: index)
        current.insert(module, at: target)
        state.settings.menuModules = current
    }

    private func canMove(_ module: ModuleID, offset: Int) -> Bool {
        guard let index = state.settings.menuModules.firstIndex(of: module) else { return false }
        return state.settings.menuModules.indices.contains(index + offset)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Vitals 设置")
                    .font(Typ.sans(15, .semibold))
                    .foregroundStyle(Pal.textPrimary)
                Text("菜单栏常驻的系统仪表盘")
                    .font(Typ.sans(10.5))
                    .foregroundStyle(Pal.textTertiary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 14)

            Hairline()

            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    section("菜单栏显示") {
                        Text("自上而下即菜单栏中从左到右的排列顺序")
                            .font(Typ.mono(8.5))
                            .foregroundStyle(Pal.textFaint)
                            .padding(.bottom, 2)
                        VStack(spacing: 2) {
                            ForEach(orderedRows) { module in
                                moduleRow(module)
                            }
                        }
                        .animation(.easeOut(duration: 0.16), value: state.settings.menuModules)
                        divider
                        toggleRow("显示指标名称", detail: "如 CPU / MEM", isOn: Binding(
                            get: { state.settings.showLabels },
                            set: { state.settings.showLabels = $0 }))
                        toggleRow("显示迷你曲线", detail: "菜单栏内 22×11 走势", isOn: Binding(
                            get: { state.settings.showSparks },
                            set: { state.settings.showSparks = $0 }))
                    }

                    section("采样") {
                        HStack {
                            Text("刷新频率")
                                .font(Typ.sans(11.5))
                                .foregroundStyle(Pal.textPrimary)
                            Spacer()
                            SegmentPicker(options: [("1 秒", 1.0), ("2 秒", 2.0), ("5 秒", 5.0)],
                                          selection: state.settings.refreshInterval,
                                          onSelect: { state.settings.refreshInterval = $0 })
                        }
                        .padding(.vertical, 4)
                        divider
                        toggleRow("统计进程排行", detail: "展开面板时更实时", isOn: Binding(
                            get: { state.settings.sampleProcesses },
                            set: { state.settings.sampleProcesses = $0 }))
                    }

                    section("更新") {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("当前版本 \(UpdateCheck.currentVersion)")
                                    .font(Typ.sans(11.5))
                                    .foregroundStyle(Pal.textPrimary)
                                updateStateLine
                            }
                            Spacer(minLength: 8)
                            updateActionButton
                        }
                        .padding(.vertical, 4)
                    }

                    section("启动") {
                        toggleRow("登录时自动启动", detail: LoginItem.isEnabled ? "已写入 LaunchAgent" : "未启用", isOn: Binding(
                            get: { state.settings.launchAtLogin },
                            set: { state.settings.launchAtLogin = $0 }))
                        HStack(spacing: 8) {
                            Text("当前版本")
                                .font(Typ.sans(11))
                                .foregroundStyle(Pal.textTertiary)
                            Spacer()
                            Text("\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") · 原生 Swift · 无第三方依赖")
                                .font(Typ.mono(9.5))
                                .foregroundStyle(Pal.textFaint)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }

            Hairline()

            HStack(spacing: 6) {
                Text("数据来源：Mach / sysctl / IOKit / SMC")
                    .font(Typ.mono(8.5))
                    .foregroundStyle(Pal.textFaint)
                Spacer()
                Button("立即刷新") { state.refreshNow() }
                    .buttonStyle(.plain)
                    .font(Typ.sans(10, .medium))
                    .foregroundStyle(Pal.textSecondary)
            }
            .padding(.horizontal, 20)
            .frame(height: 34)
        }
        .frame(width: 430, height: 660)
        .background(
            LiquidGlassPane(tint: NSColor.white.withAlphaComponent(0.58),
                            cornerRadius: 18, scrimTop: 0.40, scrimBottom: 0.58)
        )
        .preferredColorScheme(.light)
    }

    @ViewBuilder private var updateStateLine: some View {
        switch state.updateState {
        case .idle:
            Text("自动检查：每天启动时")
                .font(Typ.mono(8.5))
                .foregroundStyle(Pal.textFaint)
        case .checking:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("正在检查…").font(Typ.mono(8.5)).foregroundStyle(Pal.textTertiary)
            }
        case .upToDate:
            Text("已是最新版本")
                .font(Typ.mono(8.5))
                .foregroundStyle(Pal.memory)
        case .available(let manifest):
            Text(manifest.notes ?? "发现新版本 \(manifest.version)")
                .font(Typ.sans(9))
                .foregroundStyle(Pal.down)
                .lineLimit(2)
        case .downloading:
            Text("正在下载更新…")
                .font(Typ.mono(8.5))
                .foregroundStyle(Pal.textTertiary)
        case .installing:
            Text("正在安装，应用即将自动重启…")
                .font(Typ.sans(9))
                .foregroundStyle(Pal.cpu)
        case .error(let message):
            Text(message)
                .font(Typ.sans(9))
                .foregroundStyle(Pal.temp)
                .lineLimit(2)
        }
    }

    @ViewBuilder private var updateActionButton: some View {
        switch state.updateState {
        case .idle, .upToDate, .error:
            updateChip(title: state.updateState == .upToDate ? "再次检查" : "检查更新",
                       tint: Pal.down) { state.checkForUpdates() }
        case .checking:
            EmptyView()
        case .available(let manifest):
            updateChip(title: "更新到 \(manifest.version)", tint: Pal.memory,
                       filled: true) { state.installAvailableUpdate() }
        case .downloading:
            Text("…").font(Typ.mono(9)).foregroundStyle(Pal.textTertiary)
        case .installing:
            EmptyView()
        }
    }

    private func updateChip(title: String, tint: Color, filled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typ.sans(10, .medium))
                .foregroundStyle(filled ? Color.white : Pal.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(filled ? tint : Color.black.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1).padding(.vertical, 2)
    }

    private func chevronButton(_ symbol: String, help: String,
                               enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled else { return }
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(enabled ? Pal.textSecondary : Pal.textFaint)
                .frame(width: 16, height: 15)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    @ViewBuilder
    private func moduleRow(_ module: ModuleID) -> some View {
        let enabled = state.settings.menuModules.contains(module)
        let rank = state.settings.menuModules.firstIndex(of: module).map { $0 + 1 }
        HStack(spacing: 9) {
            Text(rank.map { String($0) } ?? "–")
                .font(Typ.mono(9.5, .medium))
                .foregroundStyle(enabled ? module.accent : Pal.textFaint)
                .frame(width: 12, alignment: .center)
            Image(systemName: module.symbol)
                .font(.system(size: 11))
                .foregroundStyle(enabled ? module.accent : Pal.textTertiary)
                .frame(width: 16)
            Text(module.title)
                .font(Typ.sans(11.5))
                .foregroundStyle(enabled ? Pal.textPrimary : Pal.textTertiary)
            Spacer()
            if enabled {
                HStack(spacing: 1) {
                    chevronButton("chevron.up", help: "在菜单栏中前移",
                                  enabled: canMove(module, offset: -1)) {
                        moveModule(module, offset: -1)
                    }
                    chevronButton("chevron.down", help: "在菜单栏中后移",
                                  enabled: canMove(module, offset: 1)) {
                        moveModule(module, offset: 1)
                    }
                }
            } else {
                Text("未启用")
                    .font(Typ.mono(8.5))
                    .foregroundStyle(Pal.textFaint)
            }
            MiniSwitch(isOn: enabled, tint: module.accent) {
                moduleBinding(module).wrappedValue.toggle()
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typ.sans(9.5, .semibold))
                .foregroundStyle(Pal.textTertiary)
                .textCase(.none)
            content()
        }
    }

    private func toggleRow(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Typ.sans(11.5))
                    .foregroundStyle(Pal.textPrimary)
                Text(detail)
                    .font(Typ.mono(8.5))
                    .foregroundStyle(Pal.textFaint)
            }
            Spacer()
            MiniSwitch(isOn: isOn.wrappedValue, tint: Pal.memory) {
                isOn.wrappedValue.toggle()
            }
        }
        .padding(.vertical, 4)
    }
}

enum LoginItem {
    static let label = "com.hepeng.vitals"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            guard let executable = Bundle.main.executablePath else { return }
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executable],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else { return }
            try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: plistURL)
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}
