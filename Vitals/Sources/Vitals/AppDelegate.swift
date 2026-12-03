import AppKit
import SwiftUI

/// NSPanel that may be dragged until its top edge reaches the very top of
/// the screen (menu-bar level). The default constraint keeps a titlebar
/// below the menu bar, which these chromeless glass panels do not need.
final class UnconstrainedPanel: NSPanel {
    // Borderless panels report canBecomeKey == false by default, which would
    // silently keep every makeKeyAndOrderFront call from working — and with it
    // the whole resign-key-to-close behaviour. Chromeless popover panels must
    // be key-able.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let target = screen ?? NSScreen.main else {
            return super.constrainFrameRect(frameRect, to: screen)
        }
        var rect = frameRect
        if rect.maxY > target.frame.maxY { rect.origin.y = target.frame.maxY - rect.height }
        if rect.minY < target.frame.minY { rect.origin.y = target.frame.minY }
        if rect.maxX > target.frame.maxX { rect.origin.x = target.frame.maxX - rect.width }
        if rect.minX < target.frame.minX { rect.origin.x = target.frame.minX }
        return rect
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = AppState()
    private var statusItem: NSStatusItem?
    private var dashboardPanel: NSPanel?
    private var settingsWindow: NSPanel?
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if Preview.renderIfRequested(state: state) { return }

        setupStatusItem()

        state.onSnapshot = { [weak self] in self?.refreshStatusItem() }
        state.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.refreshStatusItem()
            LoginItem.setEnabled(self.state.settings.launchAtLogin)
        }
        LoginItem.setEnabled(state.settings.launchAtLogin)
        state.start()
        runUpdateSelfTestIfRequested()
        runSelfTestIfRequested()
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.stop()
    }

    // MARK: Activation & blur-to-close
    //
    // The app is an accessory (LSUIElement): it never activates on its own, so
    // a window can never reliably become the global key window and
    // windowDidResignKey never fires when the user switches away. The fix used
    // by menu-bar utilities: activate explicitly while a window is shown, and
    // treat applicationDidResignActive as the master "blur" signal — it fires
    // for clicks on other apps, the desktop, and Cmd-Tab alike.

    private var previousFrontmost: NSRunningApplication?
    private var lastActivationAttempt = Date.distantPast
    private var becameActiveSinceShow = false
    private var settingsUserMoved = false

    private func activateApp() {
        // Remember who to hand activation back to; never capture ourselves.
        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmost = frontmost
        }
        becameActiveSinceShow = false
        lastActivationAttempt = Date()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        becameActiveSinceShow = true
    }

    func windowWillMove(_ notification: Notification) {
        // Fires only when the USER starts dragging; programmatic
        // setFrameOrigin does not go through here.
        if (notification.object as? NSWindow) === settingsWindow {
            settingsUserMoved = true
        }
    }


    /// Deterministic deactivation: re-activate the app that was frontmost
    /// before us. The OS treats it exactly like a user switch, so our own
    /// resignActive fires reliably (the policy-bounce trick proved racy).
    private func deactivateApp() {
        guard let previous = previousFrontmost, !previous.isTerminated else { return }
        previous.activate(options: [.activateAllWindows])
    }

    /// Self-deactivation is delayed and guarded: if a window reopened in the
    /// meantime we skip it entirely, so the late resignActive echo of our own
    /// bounce can never kill a freshly opened window.
    private func scheduleDeactivation() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            guard !(self.dashboardPanel?.isVisible == true ||
                    self.settingsWindow?.isVisible == true) else { return }
            self.deactivateApp()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        // Guard 1: activation is asynchronous; a resignActive before we ever
        // became active is just the OS settling a racing activation attempt,
        // not a user switching away.
        if !becameActiveSinceShow {
    
            return
        }
        // Guard 2: even after becoming active, a resign inside the settling
        // window is the tail of the same race. Genuine clicks elsewhere are
        // still caught by the global monitor, so this never leaks a panel.
        if Date().timeIntervalSince(lastActivationAttempt) < 0.8 {
    
            return
        }

        dismissAllWindows()
    }

    private func dismissAllWindows() {
        dashboardPanel?.orderOut(nil)
        settingsWindow?.orderOut(nil)
        state.popoverOpen = false
        removeOutsideClickMonitor()
    }

    // MARK: Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
        }
        statusItem = item
        refreshStatusItem()
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        button.image = StatusBar.image(state: state, appearance: button.effectiveAppearance)
        button.toolTip = tooltip()
    }

    private func tooltip() -> String {
        let s = state.snapshot
        var lines = ["Vitals · \(s.chip)"]
        lines.append("CPU \(Fmt.pct(s.cpu.usage))%   内存 \(Fmt.pct(s.memory.usedRatio * 100))%")
        lines.append("网络 ↓\(Fmt.rate(s.network.down).0) \(Fmt.rate(s.network.down).1)  ↑\(Fmt.rate(s.network.up).0) \(Fmt.rate(s.network.up).1)")
        if s.sensors.available {
            lines.append("CPU \(String(format: "%.1f", s.sensors.cpuTemp))°C   风扇 \(s.sensors.fans.first.map { "\(Int($0.rpm)) RPM" } ?? "—")")
        }
        return lines.joined(separator: "\n")
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            toggleDashboard()
        }
    }

    // MARK: Dashboard panel
    // A self-managed borderless panel instead of NSPopover: NSPopover draws its
    // own opaque backdrop that hides the glass material. A borderless panel
    // with a clear background lets NSGlassEffectView blur the real desktop.

    private func toggleDashboard() {
        if let panel = dashboardPanel, panel.isVisible {
            hideDashboard()
        } else {
            showDashboard()
        }
    }

    private func showDashboard() {
        let panel: NSPanel
        if let existing = dashboardPanel {
            panel = existing
        } else {
            panel = UnconstrainedPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 640),
                                       styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            // No system shadow at all: the user wants clean corners. The
            // window-level clip below also guarantees no glass falloff can
            // escape the rounded shape.
            panel.hasShadow = false
            panel.level = .statusBar
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            panel.appearance = NSAppearance(named: .aqua)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.delegate = self
            let root = PopoverRoot(state: state,
                                   onSettings: { [weak self] in self?.showSettings() },
                                   onQuit: { NSApp.terminate(nil) })
            let controller = NSHostingController(rootView: root)
            controller.view.appearance = NSAppearance(named: .aqua)
            panel.contentViewController = controller
            // Window-level rounded clip: belt and suspenders over the glass
            // pane's own clip container.
            panel.contentView?.wantsLayer = true
            panel.contentView?.layer?.cornerRadius = 18
            panel.contentView?.layer?.masksToBounds = true
            dashboardPanel = panel
        }

        settingsWindow?.orderOut(nil)
        state.popoverOpen = true
        state.refreshNow()
        activateApp()
        panel.makeKeyAndOrderFront(nil)
        installOutsideClickMonitor()
        anchorDashboard(panel)
        scheduleSettle(panel) { self.standardTopEdge() }
    }

    private func hideDashboard(keepActive: Bool = false) {
        dashboardPanel?.orderOut(nil)
        state.popoverOpen = false
        removeOutsideClickMonitor()
        if !keepActive { scheduleDeactivation() }
    }

    /// Popover behaviour for both windows: losing key focus closes them.
    /// The status-icon click is exempt for the panel, otherwise the resign
    /// would close it right before the icon's own action reopens it.
    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === dashboardPanel, dashboardPanel?.isVisible == true {
            if let frame = statusItemButtonFrame(),
               frame.contains(NSEvent.mouseLocation) { return }
            hideDashboard()
        } else if window === settingsWindow, settingsWindow?.isVisible == true {
            hideDashboard(keepActive: true)   // drops the monitor
            settingsWindow?.orderOut(nil)
            scheduleDeactivation()
        }
    }

    /// Popover-style transient behaviour: any click outside our own app
    /// (other apps, the desktop) dismisses the panel.
    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self else { return }
    
            self.dismissAllWindows()
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func statusItemButtonFrame() -> NSRect? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// Horizontally centred under the status icon, clamped to the screen;
    /// top edge at the standard line just below the menu bar.
    private func anchorUnderIconOrigin(for size: NSSize) -> NSPoint? {
        guard let iconFrame = statusItemButtonFrame(),
              iconFrame.width >= 2, iconFrame.height >= 2 else { return nil }
        let screen = NSScreen.screens.first { $0.frame.intersects(iconFrame) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return nil }
        var origin = NSPoint(x: iconFrame.midX - size.width / 2,
                             y: standardTopEdge() - size.height)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        return origin
    }

    /// Fallback for the very first click after launch, when the status
    /// button's frame is still settling: tuck under the menu bar's right
    /// edge on the same display.
    private func fixedAnchorOrigin(for size: NSSize) -> NSPoint {
        let screen = statusItemScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: visible.maxX - size.width - 12,
                             y: standardTopEdge() - size.height)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        return origin
    }

    private func statusItemScreen() -> NSScreen? {
        guard let frame = statusItemButtonFrame() else { return nil }
        return NSScreen.screens.first { $0.frame.intersects(frame) }
    }

    /// Anchor now; the icon frame can still be settling on the first click,
    /// so re-anchor a few times while the window is visible. The dashboard is
    /// not user-movable, so this never fights a drag.
    private func anchorDashboard(_ panel: NSPanel) {
        let apply = { [weak self, weak panel] in
            guard let self, let panel, panel.isVisible, self.dashboardPanel === panel else { return }
            let origin = self.anchorUnderIconOrigin(for: panel.frame.size)
                ?? self.fixedAnchorOrigin(for: panel.frame.size)
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        }
        apply()
        for delay in [0.25, 0.6, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: apply)
        }
    }

    /// Pin a window's TOP edge: the hosting view auto-resizes the window
    /// bottom-anchored when SwiftUI lays out, which pushes the top edge up.
    /// Re-asserting the top keeps the panel and settings aligned.
    private func pinTopEdge(_ window: NSPanel, top: CGFloat) {
        var origin = window.frame.origin
        origin.y = top - window.frame.height
        window.setFrameOrigin(origin)
    }

    private func standardTopEdge() -> CGFloat {
        let screen = statusItemScreen() ?? NSScreen.main
        return (screen?.visibleFrame.maxY ?? NSScreen.main?.visibleFrame.maxY ?? 900) - 12
    }

    /// Settle pass: re-pin shortly after showing, once SwiftUI has laid out.
    /// For settings, also re-centre horizontally under the dashboard while
    /// the user has not dragged the window themselves.
    private func scheduleSettle(_ window: NSPanel, top: @escaping () -> CGFloat,
                                followDashboard: Bool = false) {
        let pass = { [weak self, weak window] in
            guard let self, let window, window.isVisible else { return }
            self.pinTopEdge(window, top: top())
            if followDashboard, !self.settingsUserMoved,
               let dashboard = self.dashboardPanel {
                var origin = window.frame.origin
                origin.x = dashboard.frame.midX - window.frame.width / 2
                let visible = (NSScreen.screens.first { $0.frame.contains(dashboard.frame.origin) } ?? NSScreen.main)?.visibleFrame
                if let visible {
                    origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - window.frame.width - 8)
                }
                window.setFrameOrigin(origin)
            }
        }
        DispatchQueue.main.async(execute: pass)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: pass)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: pass)
    }

    // MARK: Context menu

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(item("打开仪表盘", #selector(openDashboard)))
        menu.addItem(.separator())

        let intervalItem = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for seconds in [1.0, 2.0, 5.0] {
            let entry = NSMenuItem(title: "\(Int(seconds)) 秒", action: #selector(setInterval(_:)), keyEquivalent: "")
            entry.tag = Int(seconds)
            entry.target = self
            entry.state = abs(state.settings.refreshInterval - seconds) < 0.01 ? .on : .off
            submenu.addItem(entry)
        }
        intervalItem.submenu = submenu
        menu.addItem(intervalItem)

        menu.addItem(item("设置…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("退出 Vitals", #selector(quit), key: "q"))

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    @objc private func openDashboard() { toggleDashboard() }
    @objc private func openSettings() { showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func setInterval(_ sender: NSMenuItem) {
        state.settings.refreshInterval = Double(sender.tag)
    }

    // MARK: Settings window

    private func showSettings() {
        hideDashboard(keepActive: true)
        if settingsWindow == nil {
            let window = UnconstrainedPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 660),
                                            styleMask: [.borderless, .nonactivatingPanel],
                                            backing: .buffered, defer: false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.isMovableByWindowBackground = true
            window.level = .floating
            window.hidesOnDeactivate = false
            window.appearance = NSAppearance(named: .aqua)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: SettingsView(state: state))
            // Window-level rounded clip, same as the dashboard panel.
            window.contentView?.wantsLayer = true
            window.contentView?.layer?.cornerRadius = 18
            window.contentView?.layer?.masksToBounds = true
            // Land on the dashboard's spot: same horizontal centre, top edge
            // pinned to the dashboard's top. The settings pane is taller, so
            // only its bottom extends further.
            if let dashboard = dashboardPanel {
                var origin = window.frame.origin
                origin.x = dashboard.frame.midX - window.frame.width / 2
                origin.y = dashboard.frame.maxY - window.frame.height
                window.setFrameOrigin(origin)
            } else if let origin = anchorUnderIconOrigin(for: window.frame.size) {
                window.setFrameOrigin(origin)
            } else {
                window.setFrameOrigin(fixedAnchorOrigin(for: window.frame.size))
            }
            settingsWindow = window
            settingsUserMoved = false
        }
        activateApp()
        if let window = settingsWindow, !settingsUserMoved, let dashboard = dashboardPanel {
            // Re-align every open: horizontal centre + top edge on the
            // dashboard, so the swap always looks like an in-place replace.
            var origin = window.frame.origin
            origin.x = dashboard.frame.midX - window.frame.width / 2
            origin.y = dashboard.frame.maxY - window.frame.height
            window.setFrameOrigin(origin)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        installOutsideClickMonitor()
        if !settingsUserMoved {
            let targetTop = dashboardPanel.map { $0.frame.maxY } ?? standardTopEdge()
            scheduleSettle(settingsWindow!, top: { targetTop }, followDashboard: true)
        }
    }

    // MARK: Update self-tests

    /// `--updatecheck`: hit the real manifest sources and print the verdict.
    /// `--updateinstall <manifestPath>`: end-to-end install against a local
    /// manifest (file:// URLs allowed), proving download → verify → swap →
    /// relaunch without touching the network.
    private func runUpdateSelfTestIfRequested() {
        let args = CommandLine.arguments
        guard args.contains("--updatecheck") || args.contains("--updateinstall") else { return }

        if let path = args.first(where: { $0.hasSuffix(".json") && args.contains("--updateinstall") }) {
            guard let data = FileManager.default.contents(atPath: path),
                  let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: data) else {
                print("selftest updateinstall: bad manifest file"); NSApp.terminate(nil); return
            }
            state.debugInjectAvailableUpdate(manifest)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                print("selftest updateinstall: starting install of \(manifest.version)")
                self?.state.installAvailableUpdate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                    print("selftest updateinstall final state: \(String(describing: self?.state.updateState))")
                    NSApp.terminate(nil)
                }
            }
            return
        }

        // --updatecheck
        state.checkForUpdates()
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            print("selftest updatecheck: \(String(describing: self?.state.updateState))")
            NSApp.terminate(nil)
        }
    }

    // MARK: Self-test (--selftest)
    // Programmatically proves blur-to-close: shows the panel, asserts it is
    // the key window, deactivates the app and asserts the windows closed.

    private func runSelfTestIfRequested() {
        guard CommandLine.arguments.contains("--selftest") else { return }
        // Early-show probe: the very first show races the menu bar's layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.showDashboard()
            print("selftest first-click origin: \(self.dashboardPanel?.frame.origin ?? .zero)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                print("selftest panel: visible=\(self.dashboardPanel?.isVisible == true) key=\(self.dashboardPanel?.isKeyWindow == true) settled=\(self.dashboardPanel?.frame.origin ?? .zero)")
                self.deactivateApp()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    print("selftest after deactivate: visible=\(self.dashboardPanel?.isVisible == true) open=\(self.state.popoverOpen)")
                    // reopen race: toggle-close then instant reopen must survive
                    self.hideDashboard()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.showDashboard()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            print("selftest reopen race: visible=\(self.dashboardPanel?.isVisible == true) key=\(self.dashboardPanel?.isKeyWindow == true)")
                            self.hideDashboard()
                            self.showSettings()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                print("selftest settings: visible=\(self.settingsWindow?.isVisible == true) key=\(self.settingsWindow?.isKeyWindow == true)")
                                self.deactivateApp()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                    print("selftest settings after deactivate: visible=\(self.settingsWindow?.isVisible == true)")
                                    NSApp.terminate(nil)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
