import AppKit
import SwiftUI

/// Offscreen rendering used to review the interface without screen capture
/// permission: `Vitals --preview <dir>` and `Vitals --dump`.
enum Preview {
    static func renderIfRequested(state: AppState) -> Bool {
        let args = CommandLine.arguments

        if args.contains("--dump") {
            dump()
            NSApp.terminate(nil)
            return true
        }

        guard let index = args.firstIndex(of: "--preview"), index + 1 < args.count else {
            return false
        }
        renderAll(into: args[index + 1])
        NSApp.terminate(nil)
        return true
    }

    // MARK: Text dump

    private static func dump() {
        let sampler = SystemSampler()
        _ = sampler.sample(includeProcesses: true)
        Thread.sleep(forTimeInterval: 1.2)
        let s = sampler.sample(includeProcesses: true)

        print("chip        \(s.chip)  model \(s.machine)  cores \(s.cpu.coreCount) (\(s.cpu.perfCores)P+\(s.cpu.effCores)E)")
        print("cpu         \(String(format: "%.1f", s.cpu.usage))%  user \(String(format: "%.1f", s.cpu.user))  sys \(String(format: "%.1f", s.cpu.system))  load \(String(format: "%.2f", s.cpu.load1))")
        print("cores       \(s.cpu.cores.map { String(format: "%.0f", $0) }.joined(separator: " "))")
        print("memory      used \(Fmt.bytes(s.memory.used)) / \(Fmt.bytes(s.memory.total))  wired \(Fmt.bytes(s.memory.wired))  app \(Fmt.bytes(s.memory.app))  comp \(Fmt.bytes(s.memory.compressed))  cached \(Fmt.bytes(s.memory.cached))  free \(Fmt.bytes(s.memory.free))")
        print("swap        \(Fmt.bytes(s.memory.swapUsed)) / \(Fmt.bytes(s.memory.swapTotal))  pressure \(s.memory.pressureText)")
        print("network     \(s.network.interface) \(s.network.ip)  down \(Fmt.rate(s.network.down).0) \(Fmt.rate(s.network.down).1)  up \(Fmt.rate(s.network.up).0) \(Fmt.rate(s.network.up).1)")
        print("network tot rx \(Fmt.bytes(Double(s.network.rxTotal)))  tx \(Fmt.bytes(Double(s.network.txTotal)))")
        print("disk        read \(Fmt.rate(s.disk.read).0) \(Fmt.rate(s.disk.read).1)  write \(Fmt.rate(s.disk.write).0) \(Fmt.rate(s.disk.write).1)")
        for v in s.disk.volumes {
            print("volume      \(v.name)  \(Fmt.bytes(v.used)) / \(Fmt.bytes(v.total))")
        }
        print("sensors     available \(s.sensors.available)  cpu \(String(format: "%.1f", s.sensors.cpuTemp))  gpu \(String(format: "%.1f", s.sensors.gpuTemp))  ssd \(String(format: "%.1f", s.sensors.ssdTemp))  power \(String(format: "%.1f", s.sensors.power))W")
        for fan in s.sensors.fans {
            print("fan         \(fan.name) \(Int(fan.rpm)) rpm  range \(Int(fan.minRPM))...\(Int(fan.maxRPM))")
        }
        print("battery     present \(s.battery.present)")
        for p in s.processes.prefix(5) {
            print(String(format: "process     %-22@ cpu %5.1f%%  mem %@", p.name as NSString, p.cpu, Fmt.bytes(p.memory)))
        }
        print("uptime      \(Fmt.uptime(s.uptime))")
    }

    // MARK: Renders

    private static func renderAll(into directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let state = AppState.preview()
        for module in ModuleID.allCases {
            let view = PopoverRoot(state: state, initialTab: module)
            capture(view, size: CGSize(width: 380, height: 640), name: "panel-\(module.rawValue).png", directory: directory)
        }
        capture(SettingsView(state: state), size: CGSize(width: 430, height: 660), name: "settings.png", directory: directory)
        menuBarStrip(state: state, directory: directory, name: "menubar.png")
    }

    private static func capture<V: View>(_ view: V, size: CGSize, name: String, directory: String) {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: .aqua)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
        window.isOpaque = true
        window.backgroundColor = NSColor(hex: 0xE9EAEE)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()

        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()

        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
        }
        window.orderOut(nil)
    }

    private static func menuBarStrip(state: AppState, directory: String, name: String) {
        // Stability check: different data must produce identical image widths.
        let originalSnapshot = state.snapshot
        state.previewSwapSnapshot {
            $0.cpu.usage = 0
            $0.memory.used = 0
            $0.network.down = 0
            $0.network.up = 0
            $0.disk.read = 0
            $0.disk.write = 0
            $0.sensors.cpuTemp = 5
        }
        let wIdle = StatusBar.image(state: state, appearance: NSAppearance(named: .darkAqua)!).size.width
        state.previewSwapSnapshot {
            $0.cpu.usage = 100
            $0.memory.used = $0.memory.total
            $0.network.down = 888_000_000
            $0.network.up = 999_000
            $0.disk.read = 1_200_000
            $0.disk.write = 4_200_000
            $0.sensors.cpuTemp = 108
        }
        let wBusy = StatusBar.image(state: state, appearance: NSAppearance(named: .darkAqua)!).size.width
        state.previewSwapSnapshot { $0 = originalSnapshot }
        let wRestored = StatusBar.image(state: state, appearance: NSAppearance(named: .darkAqua)!).size.width
        let stable = (wIdle == wBusy && wBusy == wRestored) ? "STABLE" : "JITTER!"
        print("menubar width check: idle=\(wIdle) busy=\(wBusy) restored=\(wRestored) → \(stable)")

        let dark = NSAppearance(named: .darkAqua)!
        let light = NSAppearance(named: .aqua)!
        let darkImage = StatusBar.image(state: state, appearance: dark)
        let lightImage = StatusBar.image(state: state, appearance: light)

        let width: CGFloat = 640
        let height: CGFloat = 104
        let canvas = NSImage(size: NSSize(width: width, height: height))
        canvas.lockFocus()
        NSColor(hex: 0x111214).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor(hex: 0x1F1F22).setFill()
        NSRect(x: 0, y: 54, width: width, height: 50).fill()
        NSColor(hex: 0xECECEE).setFill()
        NSRect(x: 0, y: 0, width: width, height: 50).fill()

        let darkRect = NSRect(x: width - darkImage.size.width - 32,
                              y: 54 + (50 - darkImage.size.height) / 2,
                              width: darkImage.size.width, height: darkImage.size.height)
        darkImage.draw(in: darkRect)

        let lightRect = NSRect(x: width - lightImage.size.width - 32,
                               y: (50 - lightImage.size.height) / 2,
                               width: lightImage.size.width, height: lightImage.size.height)
        lightImage.draw(in: lightRect)

        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor(hex: 0x8A9099)
        ]
        ("深色菜单栏" as NSString).draw(at: NSPoint(x: 20, y: 74), withAttributes: labelAttrs)
        ("浅色菜单栏" as NSString).draw(at: NSPoint(x: 20, y: 20), withAttributes: labelAttrs)
        canvas.unlockFocus()

        if let tiff = canvas.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
        }
    }
}
