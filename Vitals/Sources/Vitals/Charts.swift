import SwiftUI

struct TraceSeries: Identifiable {
    let id = UUID()
    var values: [Double]
    var color: Color
    var filled: Bool = true
    var lineWidth: CGFloat = 1.5
    var dashed: Bool = false
}

/// A scrolling recorder: newest sample at the right edge, a real time base,
/// an honest auto-ranged scale printed at the top right.
struct TraceChart: View {
    var series: [TraceSeries]
    var fixedMax: Double? = nil
    var ceilingCap: Double? = nil
    var height: CGFloat = 92
    /// When above zero the chart zooms into a band instead of starting at zero,
    /// which keeps slow metrics (memory, temperature) legible.
    var baseline: Double = 0
    var ceilingLabel: ((Double) -> String)? = nil

    static func niceCeiling(_ value: Double, cap: Double? = nil) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        let exponent = floor(log10(value))
        let base = pow(10, exponent)
        let normalized = value / base
        let step: Double
        switch normalized {
        case ...1: step = 1
        case ...1.5: step = 1.5
        case ...2: step = 2
        case ...2.5: step = 2.5
        case ...3: step = 3
        case ...4: step = 4
        case ...5: step = 5
        case ...7.5: step = 7.5
        default: step = 10
        }
        var result = step * base
        if let cap { result = min(result, cap) }
        return result
    }

    var body: some View {
        Canvas { ctx, size in
            let all = series.flatMap { $0.values }
            let peak = all.max() ?? 0
            let maxValue: Double = {
                if let fixedMax { return fixedMax }
                let padded = peak * 1.22
                let ceiling = Self.niceCeiling(max(padded, 0.001), cap: ceilingCap)
                return max(ceiling, 1)
            }()
            let count = max(series.map { $0.values.count }.max() ?? 0, 2)
            let floorValue = max(0, min(baseline, maxValue - 0.0001))
            let span = max(maxValue - floorValue, 0.0001)

            for fraction in [0.0, 0.5, 1.0] {
                let y = size.height * (1 - CGFloat(fraction))
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(path,
                           with: .color(.black.opacity(fraction == 0 ? 0.14 : 0.06)),
                           style: StrokeStyle(lineWidth: 0.5, dash: fraction == 0 ? [] : [2, 4]))
            }

            let step = size.width / CGFloat(count - 1)
            for i in stride(from: 0, to: count, by: 15) {
                let x = size.width - CGFloat(count - 1 - i) * step
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(path, with: .color(.black.opacity(0.05)), lineWidth: 0.5)
            }

            for s in series {
                let values = s.values
                guard values.count > 1 else { continue }
                var line = Path()
                var fillPath = Path()
                var lastPoint = CGPoint.zero
                var started = false

                for (i, v) in values.enumerated() {
                    let x = size.width - CGFloat(values.count - 1 - i) * step
                    let ratio = min(max((v - floorValue) / span, 0), 1)
                    let y = size.height - CGFloat(ratio) * (size.height - 2) - 1
                    let point = CGPoint(x: x, y: y)
                    if !started {
                        line.move(to: point)
                        fillPath.move(to: CGPoint(x: x, y: size.height))
                        fillPath.addLine(to: point)
                        started = true
                    } else {
                        line.addLine(to: point)
                        fillPath.addLine(to: point)
                    }
                    lastPoint = point
                }
                guard started else { continue }

                if s.filled {
                    fillPath.addLine(to: CGPoint(x: lastPoint.x, y: size.height))
                    fillPath.closeSubpath()
                    ctx.fill(fillPath, with: .linearGradient(
                        Gradient(colors: [s.color.opacity(0.20), s.color.opacity(0.01)]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)))
                }

                ctx.stroke(line, with: .color(s.color),
                           style: StrokeStyle(lineWidth: s.lineWidth, lineCap: .round,
                                              lineJoin: .round, dash: s.dashed ? [3, 3] : []))

                let halo = CGRect(x: lastPoint.x - 4.5, y: lastPoint.y - 4.5, width: 9, height: 9)
                ctx.fill(Path(ellipseIn: halo), with: .color(s.color.opacity(0.20)))
                let dot = CGRect(x: lastPoint.x - 2.2, y: lastPoint.y - 2.2, width: 4.4, height: 4.4)
                ctx.fill(Path(ellipseIn: dot), with: .color(s.color))
            }

            let text = ceilingLabel?(maxValue) ?? String(format: "%.0f", maxValue)
            ctx.draw(Text(text)
                        .font(Typ.mono(8.5))
                        .foregroundColor(Pal.textTertiary),
                     at: CGPoint(x: size.width - 2, y: 6), anchor: .topTrailing)
            if floorValue > 0, let label = ceilingLabel {
                ctx.draw(Text(label(floorValue))
                            .font(Typ.mono(8))
                            .foregroundColor(Pal.textFaint),
                         at: CGPoint(x: size.width - 2, y: size.height - 5), anchor: .bottomTrailing)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The instrument signature: a real time base under every trace.
struct TimeRuler: View {
    var window: Int = 60
    var body: some View {
        VStack(spacing: 2) {
            Canvas { ctx, size in
                let ticks = 12
                for i in 0...ticks {
                    let x = size.width * CGFloat(i) / CGFloat(ticks)
                    let long = i % 6 == 0
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: long ? 5 : 2.5))
                    ctx.stroke(path,
                               with: .color(.black.opacity(long ? 0.30 : 0.15)),
                               lineWidth: 0.75)
                }
            }
            .frame(height: 6)
            HStack(spacing: 0) {
                Text("−\(window)s")
                Spacer()
                Text("−\(window / 2)s")
                Spacer()
                Text("现在")
            }
            .font(Typ.mono(8))
            .foregroundStyle(Pal.textFaint)
        }
    }
}

/// Cores as two columns of meters: efficiency on the left, performance on the
/// right, which is also the order the kernel enumerates on Apple silicon.
struct CoreGrid: View {
    var cores: [Double]
    var perfCores: Int

    private func color(_ value: Double, index: Int) -> Color {
        let isPerformance = index >= cores.count - perfCores
        let base = isPerformance ? Pal.cpu : Pal.cpu.opacity(0.45)
        return value > 85 ? Pal.temp : base
    }

    private func cell(_ index: Int) -> some View {
        let value = cores[index]
        return HStack(spacing: 6) {
            Text("\(index + 1)")
                .font(Typ.mono(8))
                .foregroundStyle(Pal.textFaint)
                .frame(width: 11, alignment: .trailing)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.055))
                    Capsule().fill(color(value, index: index))
                        .frame(width: max(2, geo.size.width * CGFloat(min(value, 100) / 100)))
                }
            }
            .frame(height: 4)
            Text(String(format: "%.0f%%", value))
                .font(Typ.mono(8.5))
                .foregroundStyle(value > 85 ? Pal.temp : Pal.textTertiary)
                .frame(width: 30, alignment: .trailing)
        }
    }

    var body: some View {
        let rows = Int(ceil(Double(cores.count) / 2.0))
        VStack(spacing: 5) {
            HStack(spacing: 22) {
                Text("能效核 E")
                    .font(Typ.mono(8))
                    .foregroundStyle(Pal.textFaint)
                Spacer()
                Text("性能核 P")
                    .font(Typ.mono(8))
                    .foregroundStyle(Pal.textFaint)
            }
            ForEach(0..<max(rows, 1), id: \.self) { row in
                HStack(spacing: 22) {
                    if row < rows, row < cores.count {
                        cell(row).frame(maxWidth: .infinity)
                    }
                    if row + rows < cores.count {
                        cell(row + rows).frame(maxWidth: .infinity)
                    } else {
                        Spacer().frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

struct Meter: View {
    var value: Double
    var range: ClosedRange<Double>
    var color: Color
    var height: CGFloat = 6
    var marks: [Double] = []

    var body: some View {
        GeometryReader { geo in
            let span = max(range.upperBound - range.lowerBound, 0.001)
            let ratio = min(max((value - range.lowerBound) / span, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.08))
                Capsule().fill(color.opacity(0.85))
                    .frame(width: max(height, geo.size.width * CGFloat(ratio)))
                ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                    let x = geo.size.width * CGFloat(min(max((mark - range.lowerBound) / span, 0), 1))
                    Rectangle().fill(Color.black.opacity(0.22))
                        .frame(width: 1, height: height + 2)
                        .offset(x: min(max(x, 0), geo.size.width - 1))
                }
            }
        }
        .frame(height: height)
    }
}

struct SegmentedBar: View {
    var segments: [(value: Double, color: Color, label: String)]
    var total: Double
    var height: CGFloat = 9

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    let ratio = total > 0 ? min(max(segment.value / total, 0), 1) : 0
                    RoundedRectangle(cornerRadius: height / 2)
                        .fill(segment.color)
                        .frame(width: max(ratio > 0 ? 3 : 0, geo.size.width * CGFloat(ratio)))
                }
            }
        }
        .frame(height: height)
    }
}

struct LegendDot: View {
    var color: Color
    var label: String
    var value: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label)
                .font(Typ.sans(10.5))
                .foregroundStyle(Pal.textSecondary)
            Spacer(minLength: 4)
            Text(value)
                .font(Typ.mono(10.5))
                .foregroundStyle(Pal.textPrimary)
        }
    }
}

struct ProcessTable: View {
    enum Mode {
        case cpu, memory, disk
    }

    var rows: [ProcessSample]
    var mode: Mode
    var limit: Int = 5

    private var accent: Color {
        switch mode {
        case .cpu: return Pal.cpu
        case .memory: return Pal.memory
        case .disk: return Pal.disk
        }
    }

    private var columnTitle: String {
        switch mode {
        case .cpu: return "CPU"
        case .memory: return "内存"
        case .disk: return "磁盘 I/O"
        }
    }

    private func value(for row: ProcessSample) -> Double {
        switch mode {
        case .cpu: return row.cpu
        case .memory: return row.memory
        case .disk: return row.diskRead + row.diskWrite
        }
    }

    private func text(for row: ProcessSample) -> String {
        switch mode {
        case .cpu: return String(format: "%.1f%%", row.cpu)
        case .memory: return Fmt.bytes(row.memory)
        case .disk: return Fmt.rate(row.diskRead + row.diskWrite).0 + " " + Fmt.rate(row.diskRead + row.diskWrite).1
        }
    }

    private var maxValue: Double {
        max(rows.map { value(for: $0) }.max() ?? 1, 0.001)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("进程")
                    .font(Typ.sans(9.5, .medium))
                    .foregroundStyle(Pal.textTertiary)
                Spacer()
                Text(columnTitle)
                    .font(Typ.sans(9.5, .medium))
                    .foregroundStyle(Pal.textTertiary)
            }
            .padding(.bottom, 4)

            ForEach(Array(rows.prefix(limit).enumerated()), id: \.element.id) { index, row in
                ZStack(alignment: .bottomLeading) {
                    HStack(spacing: 7) {
                        Text("\(index + 1)")
                            .font(Typ.mono(8.5))
                            .foregroundStyle(Pal.textFaint)
                            .frame(width: 10, alignment: .leading)
                        Text(row.name)
                            .font(Typ.sans(11))
                            .foregroundStyle(Pal.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(text(for: row))
                            .font(Typ.mono(10.5, .medium))
                            .foregroundStyle(Pal.textSecondary)
                    }
                    .frame(height: 20)

                    GeometryReader { geo in
                        Rectangle()
                            .fill(accent.opacity(0.45))
                            .frame(width: geo.size.width * CGFloat(min(max(value(for: row) / maxValue, 0), 1)),
                                   height: 1.5)
                            .offset(y: 19)
                    }
                    .frame(height: 20)
                }
                .frame(height: 20)

                if index < min(rows.count, limit) - 1 {
                    Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
                }
            }
        }
    }
}

struct VolumeRow: View {
    var volume: VolumeInfo
    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(volume.name)
                    .font(Typ.sans(11, .medium))
                    .foregroundStyle(Pal.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 0) {
                    Text(Fmt.bytes(volume.used))
                        .font(Typ.mono(10, .medium))
                        .foregroundStyle(Pal.textSecondary)
                    Text(" / \(Fmt.bytes(volume.total))")
                        .font(Typ.mono(10))
                        .foregroundStyle(Pal.textTertiary)
                }
            }
            Meter(value: volume.used, range: 0...max(volume.total, 1),
                  color: volume.ratio > 0.9 ? Pal.temp : (volume.ratio > 0.75 ? Pal.cpu : Pal.disk),
                  height: 4)
        }
    }
}
