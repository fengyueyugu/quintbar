import SwiftUI

enum MonitorFormat {
    static func temperature(_ value: Double?) -> String {
        value.map { String(format: "%.1f°C", $0) } ?? "—"
    }

    static func bytes(_ bytes: Double, memory: Bool = false, precision: Int = 1) -> String {
        let base = memory ? 1024.0 : 1000.0
        var size = max(0, bytes)
        var unit = 0
        while size >= base && unit < 4 { size /= base; unit += 1 }
        return String(format: "%.*f", unit < 2 ? 0 : precision, size) + " " + ["B", "KB", "MB", "GB", "TB"][unit]
    }

    static func speed(_ rate: Double?) -> String {
        rate.map { bytes($0) + "/s" } ?? "—"
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds / 3600)
        if hours >= 24 { return "\(hours / 24) 天 \(hours % 24) 小时" }
        return "\(hours) 小时 \(Int(seconds / 60) % 60) 分"
    }
}

extension MenuBarPalette {
    func accent(_ metric: MonitorMetric) -> Color {
        switch metric {
        case .cpu: return blue
        case .disk: return aqua
        case .memory: return purple
        case .thermal: return amber
        case .network: return blue
        }
    }
}

struct MonitorTapStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : over ? 0.08 : 0)))
            .scaleEffect(!reduce && configuration.isPressed ? 0.97 : 1)
            .animation(reduce ? nil : .easeOut(duration: 0.13), value: over)
            .onHover { over = $0 }
    }
}

// Menu-bar and dashboard samples have different spacing. Use one time axis
// for drawing, hover selection and the age label.
struct MonitorTimeline {
    var times: [TimeInterval] = []
    var span: TimeInterval { max(0, (times.last ?? 0) - (times.first ?? 0)) }

    func fraction(at index: Int, count: Int) -> Double {
        guard count > 1 else { return 1 }
        guard times.count == count, span > 0 else { return Double(index) / Double(count - 1) }
        return (times[index] - times[0]) / span
    }

    func nearest(to position: Double) -> Int? {
        guard !times.isEmpty else { return nil }
        let target = times[0] + position * span
        return times.indices.min { abs(times[$0] - target) < abs(times[$1] - target) }
    }
}

struct MonitorTrace: View {
    let series: [[Double]]
    let colors: [Color]
    var ceiling: Double = 1
    var grid = true
    var cursor: Int?
    var timeline = MonitorTimeline()

    // Keep samples in Double until the normalized value enters the drawing space.
    func points(for values: [Double], in size: CGSize) -> [CGPoint] {
        let height = size.height - 6
        let limit = max(ceiling, 0.0001)
        return values.enumerated().map { i, value in
            let x: CGFloat = 3 + (size.width - 7) * CGFloat(timeline.fraction(at: i, count: values.count))
            let fraction = min(1, max(0, value / limit))
            return CGPoint(x: x, y: 3 + height * CGFloat(1 - fraction))
        }
    }

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height - 6
            if grid {
                var mesh = Path()
                for line in 0...4 {
                    let y = 3 + h * CGFloat(line) / 4
                    mesh.move(to: CGPoint(x: 0, y: y))
                    mesh.addLine(to: CGPoint(x: w, y: y))
                }
                for line in 0...10 {
                    let x = w * CGFloat(line) / 10
                    mesh.move(to: CGPoint(x: x, y: 3))
                    mesh.addLine(to: CGPoint(x: x, y: h + 3))
                }
                context.stroke(mesh, with: .color(.primary.opacity(0.09)), lineWidth: 0.6)
            }
            for (values, color) in zip(series, colors) where !values.isEmpty {
                let points = self.points(for: values, in: size)
                guard let first = points.first, let last = points.last else { continue }
                var path = Path()
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                var wash = path
                wash.addLine(to: CGPoint(x: last.x, y: h + 3))
                wash.addLine(to: CGPoint(x: first.x, y: h + 3))
                wash.closeSubpath()
                context.fill(wash, with: .linearGradient(Gradient(colors: [color.opacity(0.46), color.opacity(0.035)]),
                    startPoint: CGPoint(x: 0, y: points.map(\.y).min() ?? 0), endPoint: CGPoint(x: 0, y: h + 3)))
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                let marker: CGPoint
                if let cursor, points.indices.contains(cursor) {
                    marker = points[cursor]
                    context.fill(Path(CGRect(x: marker.x, y: 0, width: 1, height: h + 5)), with: .color(color.opacity(0.38)))
                } else { marker = last }
                context.fill(Path(ellipseIn: CGRect(x: marker.x - 2.7, y: marker.y - 2.7, width: 5.4, height: 5.4)), with: .color(color))
            }
        }.accessibilityHidden(true)
    }
}

struct MonitorSegment {
    let label: String
    let value: Double
    let color: Color
}

struct MonitorCapacityBar: View {
    let segments: [MonitorSegment]
    let total: Double
    var body: some View {
        GeometryReader { box in
            Canvas { context, size in
                var x: CGFloat = 0
                for segment in segments {
                    let width = box.size.width * CGFloat(max(0, segment.value / max(1, total)))
                    let bar = CGRect(x: x, y: 0, width: max(0, width - 1), height: size.height)
                    context.fill(Path(bar), with: .color(segment.color))
                    x += width
                }
            }
        }
        .background(Color.primary.opacity(0.11))
        .frame(height: 6).clipShape(Capsule()).accessibilityHidden(true)
    }
}

/// Both the track and each colored segment use the same inset circle.
/// Filled sectors avoid a centered stroke extending outside the drawing bounds.
private struct MonitorArc: Shape {
    let start: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2 - 2
        let inner = outer - 13
        guard inner > 0, end > start else { return Path() }
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: .degrees(start),
                    endAngle: .degrees(end), clockwise: false)
        path.addArc(center: center, radius: inner, startAngle: .degrees(end),
                    endAngle: .degrees(start), clockwise: true)
        path.closeSubpath()
        return path
    }
}

struct MonitorRing: View {
    let segments: [MonitorSegment]
    let total: Double
    let free: String

    private var arcs: [(shape: MonitorArc, color: Color)] {
        guard total > 0 else { return [] }
        var angle = -90.0
        var result: [(MonitorArc, Color)] = []
        for segment in segments where segment.value > 0 {
            let span = min(270 - angle, 360 * segment.value / total)
            guard span > 0 else { break }
            let gap = min(1.4, span / 8)
            result.append((MonitorArc(start: angle, end: angle + span - gap), segment.color))
            angle += span
        }
        return result
    }

    var body: some View {
        ZStack {
            MonitorArc(start: -90, end: 270).fill(Color.primary.opacity(0.10))
            ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                arc.shape.fill(arc.color)
            }
            VStack(spacing: 3) {
                Text(free).font(.system(size: 17, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text("可用").font(.caption).opacity(0.82)
            }.frame(width: 98)
        }
        .frame(width: 134, height: 134)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

extension SystemSample {
    func memorySegments(_ ink: MenuBarPalette) -> [MonitorSegment] {
        guard let m = memoryBreakdown else { return [] }
        return [.init(label: "应用内存", value: m.app, color: ink.blue),
                .init(label: "联动内存", value: m.wired, color: ink.purple),
                .init(label: "已压缩", value: m.compressed, color: ink.aqua)]
    }

    func cpuGraph(_ ink: MenuBarPalette, cursor: Int? = nil) -> some View {
        MonitorTrace(series: [history.map(\.user), history.map(\.system)], colors: [ink.blue, ink.pink],
                     cursor: cursor, timeline: .init(times: history.map(\.time)))
    }
    func diskGraph(_ ink: MenuBarPalette, cursor: Int? = nil) -> some View {
        let peak = ioHistory.map { max($0.read, $0.write) }.max() ?? 1
        return MonitorTrace(series: [ioHistory.map(\.read), ioHistory.map(\.write)], colors: [ink.aqua, ink.purple],
                            ceiling: max(1000, peak * 1.05), cursor: cursor, timeline: .init(times: ioHistory.map(\.time)))
    }
    func trafficGraph(_ ink: MenuBarPalette, grid: Bool = true, cursor: Int? = nil) -> some View {
        let peak = transfers.map { max($0.down, $0.up) }.max() ?? 1
        return MonitorTrace(series: [transfers.map(\.down), transfers.map(\.up)], colors: [ink.blue, ink.aqua],
                            ceiling: max(1000, peak * 1.05), grid: grid, cursor: cursor, timeline: .init(times: transfers.map(\.time)))
    }
}
