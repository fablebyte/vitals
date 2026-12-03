import SwiftUI

struct PulseDot: View {
    @State private var dim = false
    var body: some View {
        Circle()
            .fill(Pal.memory)
            .frame(width: 4.5, height: 4.5)
            .opacity(dim ? 0.3 : 1)
            .animation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true), value: dim)
            .onAppear { dim = true }
    }
}

struct FooterButton: View {
    var symbol: String
    var help: String
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hover ? Pal.textPrimary : Pal.textTertiary)
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

struct PopoverRoot: View {
    @ObservedObject var state: AppState
    var initialTab: ModuleID
    var onSettings: () -> Void
    var onQuit: () -> Void

    @State private var tab: ModuleID

    init(state: AppState,
         initialTab: ModuleID = .cpu,
         onSettings: @escaping () -> Void = {},
         onQuit: @escaping () -> Void = {}) {
        self.state = state
        self.initialTab = initialTab
        self.onSettings = onSettings
        self.onQuit = onQuit
        _tab = State(initialValue: initialTab)
    }

    private var availableTabs: [ModuleID] {
        ModuleID.allCases.filter { module in
            switch module {
            case .battery: return state.batteryPresent
            case .sensors: return true
            default: return true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabRail
            Hairline()
            ScrollView(.vertical, showsIndicators: false) {
                ModuleView(state: state, module: tab)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 12)
            }
            .frame(maxHeight: .infinity)
            Hairline()
            footer
        }
        .frame(width: 380, height: 640)
        .background(
            LiquidGlassPane(tint: NSColor.white.withAlphaComponent(0.58),
                            cornerRadius: 18, scrimTop: 0.40, scrimBottom: 0.58)
        )
        .preferredColorScheme(.light)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.chipLabel)
                    .font(Typ.sans(13, .semibold))
                    .foregroundStyle(Pal.textPrimary)
                Text("\(state.machineLabel) · \(state.snapshot.cpu.coreCount) 核 · \(Fmt.bytes(state.snapshot.memory.total))")
                    .font(Typ.mono(9))
                    .foregroundStyle(Pal.textTertiary)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                Text("运行 \(Fmt.uptime(state.snapshot.uptime))")
                    .font(Typ.mono(9.5))
                    .foregroundStyle(Pal.textSecondary)
                HStack(spacing: 5) {
                    PulseDot()
                    Text("实时")
                        .font(Typ.sans(9))
                        .foregroundStyle(Pal.textTertiary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 10)
    }

    private var tabRail: some View {
        HStack(spacing: 0) {
            ForEach(availableTabs) { module in
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { tab = module }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: module.symbol)
                            .font(.system(size: 12.5, weight: .medium))
                        Text(module.title)
                            .font(Typ.sans(9.5, tab == module ? .semibold : .regular))
                    }
                    .foregroundStyle(tab == module ? module.accent : Pal.textTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(module.accent)
                            .frame(height: 1.5)
                            .padding(.horizontal, 11)
                            .opacity(tab == module ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(module.title)
            }
        }
        .padding(.horizontal, 6)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("每 \(String(format: "%g", state.settings.refreshInterval)) 秒刷新")
                .font(Typ.mono(8.5))
                .foregroundStyle(Pal.textFaint)
            Spacer()
            FooterButton(symbol: "arrow.clockwise", help: "立即刷新") {
                state.refreshNow()
            }
            FooterButton(symbol: "gearshape", help: "设置…", action: onSettings)
            FooterButton(symbol: "power", help: "退出 Vitals", action: onQuit)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }
}


