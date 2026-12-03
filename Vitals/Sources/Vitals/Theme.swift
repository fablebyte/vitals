import SwiftUI
import AppKit

// MARK: - Palette
// Light instrument palette, matching macOS system chrome: frosted white
// glass, ink-black type, one deepened signal colour per metric.

enum Pal {
    static let panel      = Color(hex: 0xF5F6F8)
    static let panelDeep  = Color(hex: 0xEBEDF0)
    static let raised     = Color(hex: 0xFFFFFF)
    static let hairline   = Color.black.opacity(0.09)
    static let hairlineStrong = Color.black.opacity(0.16)

    static let textPrimary   = Color(hex: 0x1D1F24)
    static let textSecondary = Color(hex: 0x565D69)
    static let textTertiary  = Color(hex: 0x7A818D)
    static let textFaint     = Color(hex: 0x9AA0AB)

    static let cpu     = Color(hex: 0xB8820F)
    static let memory  = Color(hex: 0x1E8E63)
    static let down    = Color(hex: 0x2478C8)
    static let up      = Color(hex: 0xD95F3C)
    static let disk    = Color(hex: 0x7A57D9)
    static let temp    = Color(hex: 0xD14A3D)
    static let power   = Color(hex: 0x7E9A1E)
    static let battery = Color(hex: 0x4C9A28)
    static let idle    = Color(hex: 0x7B8494)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

// MARK: - Type
// Two voices only: a mono face for every measured value, the system sans
// for the few words around them. Numbers never shift width.

enum Typ {
    /// The hero number: SF Pro at light weight with tabular digits, so it
    /// keeps the width of an instrument readout without the typewriter feel.
    static func readout(_ size: CGFloat = 40) -> Font {
        .system(size: size, weight: .light).monospacedDigit()
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Formatting

enum Fmt {
    /// Value + unit for a transfer rate, e.g. (1.24, "MB/s").
    static func rate(_ bytesPerSec: Double) -> (String, String) {
        guard bytesPerSec.isFinite, bytesPerSec > 0 else { return ("0", "B/s") }
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var v = bytesPerSec
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        if v >= 100 { return (String(format: "%.0f", v), units[i]) }
        if v >= 10 { return (String(format: "%.1f", v), units[i]) }
        return (String(format: "%.2f", v), units[i])
    }

    /// Compact rate for the menu bar: "1.2M", "84K", "0".
    static func compactRate(_ bytesPerSec: Double) -> String {
        guard bytesPerSec.isFinite, bytesPerSec > 0 else { return "0" }
        if bytesPerSec < 1024 { return "\(Int(bytesPerSec))" }
        let units = ["K", "M", "G", "T"]
        var v = bytesPerSec / 1024
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        if v >= 100 { return String(format: "%.0f%@", v, units[i]) }
        if v >= 10 { return String(format: "%.1f%@", v, units[i]) }
        return String(format: "%.1f%@", v, units[i])
    }

    /// Bytes, human readable, e.g. "12.4 GB".
    static func bytes(_ bytes: Double) -> String {
        guard bytes.isFinite, bytes > 0 else { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = bytes
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        if i == 0 { return String(format: "%.0f %@", v, units[i]) }
        if v >= 100 { return String(format: "%.0f %@", v, units[i]) }
        return String(format: "%.1f %@", v, units[i])
    }

    static func gb(_ bytes: Double) -> String {
        String(format: "%.1f GB", bytes / 1_073_741_824)
    }

    static func pct(_ v: Double, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f", v)
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d) 天 \(String(format: "%02d", h)):\(String(format: "%02d", m))" }
        if h > 0 { return "\(h):\(String(format: "%02d", m))" }
        return "\(m) 分"
    }

    static func minutes(_ m: Int) -> String {
        if m <= 0 { return "—" }
        let h = m / 60, mm = m % 60
        return h > 0 ? "\(h) 小时 \(mm) 分" : "\(mm) 分"
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}

// MARK: - Shared view atoms

struct Hairline: View {
    var opacity: Double = 0.09
    var body: some View {
        Rectangle().fill(Color.black.opacity(opacity)).frame(height: 1)
    }
}

struct SectionLabel: View {
    let text: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(Typ.sans(11, .semibold))
                .foregroundStyle(Pal.textSecondary)
            Spacer(minLength: 6)
            if let trailing {
                Text(trailing)
                    .font(Typ.mono(9.5))
                    .foregroundStyle(Pal.textTertiary)
            }
        }
    }
}
