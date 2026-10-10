import SwiftUI
import FanlineCore
import FanlineHardware

enum FanlineType {
    /// Readouts share one rounded, fixed-width numeral face.
    static func numeral(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

/// A tinted container with one hairline edge; depth comes from tone, not shadow.
struct FanlinePanel: ViewModifier {
    var cornerRadius: CGFloat = 10
    var well = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill: Color = well
            ? (dark ? Color.black.opacity(0.22) : Color.white.opacity(0.72))
            : Color.primary.opacity(dark ? 0.055 : 0.035)
        content
            .background(fill, in: shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(dark ? 0.10 : 0.09), lineWidth: 1 / displayScale)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func fanlinePanel(cornerRadius: CGFloat = 10, well: Bool = false) -> some View {
        modifier(FanlinePanel(cornerRadius: cornerRadius, well: well))
    }
}

enum FanlineReading {
    static let temperatureRange: ClosedRange<Double> = 20...110

    static func fraction(_ value: Double, in range: ClosedRange<Double>) -> Double? {
        guard value.isFinite, range.upperBound > range.lowerBound else { return nil }
        return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    static func fraction(of fan: FanReading) -> Double? {
        guard fan.minRPM.isFinite, fan.maxRPM.isFinite, fan.maxRPM > 0 else { return nil }
        // Fans idle below their rated minimum, so the scale starts at rest.
        return fraction(fan.actualRPM, in: 0...fan.maxRPM)
    }

    static func targetFraction(of fan: FanReading) -> Double? {
        guard let target = fan.targetRPM, fan.maxRPM.isFinite, fan.maxRPM > 0 else { return nil }
        return fraction(target, in: 0...fan.maxRPM)
    }

    /// The hardware layer numbers fans in English; show that numbering in the app language.
    static func name(of fan: FanReading) -> String {
        fan.name == "Fan \(fan.id + 1)" ? L10n.tr("Fan %d", fan.id + 1) : fan.name
    }

    static let missing = "–"

    static func rpm(_ value: Double) -> String {
        value.isFinite && value >= 0 ? Int(value.rounded()).formatted() : missing
    }

    /// Warm tints mark the temperatures where custom control backs off.
    static func temperatureTint(_ celsius: Double?) -> Color {
        guard let celsius else { return .accentColor }
        if celsius >= 95 { return .red }
        if celsius >= 85 { return .orange }
        return .accentColor
    }
}

private struct DialArc: Shape {
    var fraction: Double
    var inset: CGFloat

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) / 2 - inset,
            startAngle: .degrees(135),
            endAngle: .degrees(135 + 270 * min(1, max(0, fraction))),
            clockwise: false
        )
        return path
    }
}

private struct DialTicks: Shape {
    var count = 30
    var majorEvery = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2 - 0.5
        for index in 0...count {
            let angle = (135 + 270 * Double(index) / Double(count)) * .pi / 180
            let length: CGFloat = index % majorEvery == 0 ? 4.5 : 2.5
            path.move(to: CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer))
            path.addLine(to: CGPoint(x: center.x + cos(angle) * (outer - length), y: center.y + sin(angle) * (outer - length)))
        }
        return path
    }
}

/// A 270° instrument dial. `marker` shows a requested target on the same scale.
struct DialGauge: View {
    let fraction: Double?
    var marker: Double?
    var tint: Color = .accentColor
    let value: String
    let unit: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            DialTicks().stroke(Color.primary.opacity(0.20), lineWidth: 1)
            DialArc(fraction: 1, inset: 10)
                .stroke(Color.primary.opacity(0.09), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            DialArc(fraction: fraction ?? 0, inset: 10)
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.5), tint], center: .center,
                                    startAngle: .degrees(120), endAngle: .degrees(120 + 285 * max(0.2, fraction ?? 0))),
                    style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
                )
                .opacity(fraction == nil ? 0 : 1)
                .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: fraction)
            if let marker {
                GeometryReader { geometry in
                    let radius = min(geometry.size.width, geometry.size.height) / 2 - 10
                    let angle = (135 + 270 * marker) * .pi / 180
                    Capsule()
                        .fill(Color.primary.opacity(0.85))
                        .frame(width: 2, height: 9)
                        .rotationEffect(.radians(angle + .pi / 2))
                        .position(x: geometry.size.width / 2 + cos(angle) * radius,
                                  y: geometry.size.height / 2 + sin(angle) * radius)
                }
            }
            VStack(spacing: 0) {
                Text(value)
                    .font(FanlineType.numeral(19))
                    .foregroundStyle(fraction == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: value)
                Text(unit)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A hairline level meter for compact readouts.
struct LevelBar: View {
    let fraction: Double?
    var tint: Color = .accentColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule().fill(tint)
                    .frame(width: max(3, geometry.size.width * (fraction ?? 0)))
                    .opacity(fraction == nil ? 0 : 1)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: fraction)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Recent temperature on a time axis; gaps in sampling stay proportional.
struct TemperatureTrend: View {
    let samples: [TelemetrySample]
    let window: TimeInterval
    let unit: TemperatureUnit

    private var readings: [(time: Date, value: Double)] {
        samples.compactMap { sample in sample.temperature.map { (sample.time, $0) } }
    }

    var body: some View {
        let readings = readings
        let low = readings.map(\.value).min()
        let high = readings.map(\.value).max()
        HStack(spacing: 8) {
            VStack(alignment: .trailing) {
                Text(label(high))
                Spacer(minLength: 0)
                Text(label(low))
            }
            .font(.system(size: 9.5).monospacedDigit())
            .foregroundStyle(.tertiary)
            .frame(width: 24, alignment: .trailing)
            GeometryReader { geometry in
                let points = plot(readings, in: geometry.size, low: low, high: high)
                ZStack {
                    Path { path in
                        for y in [0.5, geometry.size.height - 0.5] {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                        }
                    }
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    if points.count > 1, let first = points.first, let last = points.last {
                        Path { path in
                            path.addLines(points)
                            path.addLine(to: CGPoint(x: last.x, y: geometry.size.height))
                            path.addLine(to: CGPoint(x: first.x, y: geometry.size.height))
                            path.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom))
                        Path { $0.addLines(points) }
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                    if let last = points.last {
                        Circle().fill(Color.accentColor).frame(width: 5, height: 5).position(last)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func label(_ celsius: Double?) -> String {
        guard let celsius else { return "—" }
        return String(format: "%.0f°", unit.display(celsius))
    }

    private func plot(_ readings: [(time: Date, value: Double)], in size: CGSize, low: Double?, high: Double?) -> [CGPoint] {
        guard let low, let high, let latest = readings.last?.time, size.width > 0, size.height > 6 else { return [] }
        let span = max(1, high - low)
        return readings.map { reading in
            let age = latest.timeIntervalSince(reading.time)
            let level = high == low ? 0.5 : (reading.value - low) / span
            return CGPoint(x: size.width - 3 - CGFloat(min(1, max(0, age / window))) * (size.width - 3),
                           y: 3 + CGFloat(1 - level) * (size.height - 6))
        }
    }
}
