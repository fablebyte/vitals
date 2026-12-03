import AppKit

/// Draws the menu-bar strip by hand. Every value is rendered with a fixed
/// character count in a true monospaced face, so the image width — and the
/// whole menu bar layout — never shifts between updates.
enum StatusBar {
    struct Segment {
        var symbol: String
        var tag: String?
        var value: String
        var color: NSColor
        var spark: [Double]?
        var sparkMax: Double = 100
    }

    // MARK: Fixed-width value formatting
    // All formatters return a constant number of characters; the value font
    // below is truly monospaced (spaces included), so every string measures
    // the same width.

    /// " 14%" / "100%" — always 4 characters.
    private static func pct(_ v: Double) -> String {
        String(format: "%3.0f%%", min(max(v, 0), 100))
    }

    /// " 62°C" — always 5 characters, 3 digits so 108° fits without reflow.
    private static func temp(_ v: Double) -> String {
        String(format: "%3.0f°C", max(0, min(v, 999)))
    }

    /// "  0B" / "84K"→" 84K" / "415K" / "1.2M" — always 4 characters.
    /// Units step at 1000 so the number never exceeds three digits.
    private static func rate(_ v: Double) -> String {
        guard v.isFinite, v > 0 else { return "  0B" }
        let units: [(Character, Double)] = [("B", 1), ("K", 1_000), ("M", 1_000_000), ("G", 1_000_000_000)]
        var chosen = units[0]
        for unit in units where v >= unit.1 { chosen = unit }
        let n = v / chosen.1
        let number: String
        if n >= 10 {
            number = String(format: "%.0f", min(n, 999))
        } else {
            number = String(format: "%.1f", n)
        }
        let padded = number.count >= 3
            ? String(number.suffix(3))
            : String(repeating: " ", count: 3 - number.count) + number
        return padded + String(chosen.0)
    }

    static func segments(state: AppState) -> [Segment] {
        let s = state.snapshot
        let h = state.history
        var result: [Segment] = []

        for module in state.settings.menuModules {
            switch module {
            case .cpu:
                result.append(Segment(symbol: module.symbol,
                                      tag: state.settings.showLabels ? "CPU" : nil,
                                      value: pct(s.cpu.usage),
                                      color: NSColor(hex: 0xF0B44C),
                                      spark: h.cpu, sparkMax: 100))
            case .memory:
                result.append(Segment(symbol: module.symbol,
                                      tag: state.settings.showLabels ? "MEM" : nil,
                                      value: pct(s.memory.usedRatio * 100),
                                      color: NSColor(hex: 0x4FD1A5),
                                      spark: h.memory, sparkMax: 100))
            case .network:
                result.append(Segment(symbol: module.symbol,
                                      tag: state.settings.showLabels ? "NET" : nil,
                                      value: "↓\(rate(s.network.down)) ↑\(rate(s.network.up))",
                                      color: NSColor(hex: 0x5CB8FF),
                                      spark: h.down, sparkMax: max(h.down.max() ?? 1, 1)))
            case .disk:
                result.append(Segment(symbol: module.symbol,
                                      tag: state.settings.showLabels ? "DSK" : nil,
                                      value: "R\(rate(s.disk.read)) W\(rate(s.disk.write))",
                                      color: NSColor(hex: 0xA98CFF),
                                      spark: h.read, sparkMax: max(h.read.max() ?? 1, 1)))
            case .sensors:
                result.append(Segment(symbol: module.symbol,
                                      tag: state.settings.showLabels ? "TMP" : nil,
                                      value: temp(s.sensors.cpuTemp),
                                      color: NSColor(hex: 0xFF6F61),
                                      spark: h.temp, sparkMax: 100))
            case .battery:
                result.append(Segment(symbol: module.symbol,
                                      tag: state.settings.showLabels ? "BAT" : nil,
                                      value: pct(s.battery.percent),
                                      color: NSColor(hex: 0x9BE36B),
                                      spark: nil))
            }
        }
        return result
    }

    /// Canonical measurement strings: same character counts as every value the
    /// formatters can emit, used to compute the slot widths once.
    private static func canonicalValue(_ module: ModuleID) -> String {
        switch module {
        case .cpu, .memory, .battery: return "100%"
        case .network: return "↓888M ↑888M"
        case .disk: return "R888M W888M"
        case .sensors: return "888°C"
        }
    }

    static func image(state: AppState, appearance: NSAppearance? = nil) -> NSImage {
        let segs = segments(state: state)
        let height: CGFloat = 22
        let appearance = appearance ?? NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // True monospace: digits, spaces and punctuation share one advance width.
        let valueFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        let tagFont = NSFont.systemFont(ofSize: 8.5, weight: .semibold)
        let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.labelColor]
        let tagAttrs: [NSAttributedString.Key: Any] = [.font: tagFont, .foregroundColor: NSColor.secondaryLabelColor]

        func width(_ text: String, _ attrs: [NSAttributedString.Key: Any]) -> CGFloat {
            ceil((text as NSString).size(withAttributes: attrs).width)
        }

        // Slot widths come from canonical strings, never from the live value,
        // so rounding jitter cannot change the layout either.
        var layout: [(segment: Segment, icon: CGFloat, tag: CGFloat, value: CGFloat)] = []
        for seg in segs {
            let module = state.settings.menuModules[layout.count]
            let iconW: CGFloat = 13
            let tagW = seg.tag.map { width($0, tagAttrs) + 3 } ?? 0
            let valueW = width(canonicalValue(module), valueAttrs)
            layout.append((seg, iconW, tagW, valueW))
        }

        let showSparks = state.settings.showSparks
        var total: CGFloat = 3
        for item in layout {
            total += item.icon + item.tag + item.value + (showSparks && item.segment.spark != nil ? 26 : 0)
        }
        total += CGFloat(max(0, layout.count - 1)) * 10 + 3

        let image = NSImage(size: NSSize(width: max(total, 24), height: height), flipped: false) { rect in
            appearance.performAsCurrentDrawingAppearance {
                var x: CGFloat = 3

                func tint(_ color: NSColor) -> NSColor {
                    isDark ? color : color.blended(withFraction: 0.28, of: .black) ?? color
                }

                for item in layout {
                    let seg = item.segment
                    let color = tint(seg.color)

                    if let icon = NSImage(systemSymbolName: seg.symbol, accessibilityDescription: nil)?
                        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
                            .applying(.init(hierarchicalColor: color))) {
                        let size = icon.size
                        icon.draw(in: NSRect(x: x + (13 - size.width) / 2,
                                             y: (height - size.height) / 2 + 0.5,
                                             width: size.width, height: size.height))
                    }
                    x += item.icon

                    if let tag = seg.tag {
                        let attrs: [NSAttributedString.Key: Any] = [.font: tagFont,
                                                                    .foregroundColor: NSColor.secondaryLabelColor]
                        let size = (tag as NSString).size(withAttributes: attrs)
                        (tag as NSString).draw(at: NSPoint(x: x, y: (height - size.height) / 2),
                                               withAttributes: attrs)
                        x += item.tag
                    }

                    // Draw into the fixed slot; the string is constant-width by
                    // construction, and clipping guards pathological values.
                    let clip = NSRect(x: x, y: 0, width: item.value, height: height)
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: clip).addClip()
                    (seg.value as NSString).draw(at: NSPoint(x: x, y: (height - 13) / 2 + 0.2),
                                                 withAttributes: valueAttrs)
                    NSGraphicsContext.restoreGraphicsState()
                    x += item.value

                    if showSparks, let values = seg.spark, values.count > 1 {
                        let sparkRect = NSRect(x: x + 4, y: (height - 10) / 2, width: 22, height: 10)
                        drawSpark(values, max: seg.sparkMax, color: color, in: sparkRect)
                        x += 26
                    }

                    x += 10
                }
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawSpark(_ values: [Double], max maxValue: Double, color: NSColor, in rect: NSRect) {
        let base = NSBezierPath()
        base.move(to: NSPoint(x: rect.minX, y: rect.minY + 0.5))
        base.line(to: NSPoint(x: rect.maxX, y: rect.minY + 0.5))
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        base.lineWidth = 0.75
        base.stroke()

        let path = NSBezierPath()
        path.lineWidth = 1.1
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        let span = max(maxValue, 0.0001)
        for (i, value) in values.enumerated() {
            let px = rect.minX + rect.width * CGFloat(i) / CGFloat(max(values.count - 1, 1))
            let ratio = min(max(value / span, 0), 1)
            let py = rect.minY + 1 + (rect.height - 2) * CGFloat(ratio)
            if i == 0 { path.move(to: NSPoint(x: px, y: py)) } else { path.line(to: NSPoint(x: px, y: py)) }
        }
        color.withAlphaComponent(0.92).setStroke()
        path.stroke()

        if let last = values.last {
            let ratio = min(max(last / span, 0), 1)
            let py = rect.minY + 1 + (rect.height - 2) * CGFloat(ratio)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.maxX - 1.4, y: py - 1.4, width: 2.8, height: 2.8)).fill()
        }
    }
}
