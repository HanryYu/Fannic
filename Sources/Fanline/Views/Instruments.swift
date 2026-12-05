import SwiftUI
import FanlineCore
import FanlineHardware

enum FanlineType {
    /// Readouts share one fixed-width numeral face.
    static func numeral(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    /// Large, light figures for the reading a surface is about.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: size >= 48 ? .thin : .light).monospacedDigit()
    }
}

enum FanlineMotion {
    /// Hover, press and selection: short enough to read as the control itself.
    static let feedback = Animation.easeOut(duration: 0.12)
    /// Elements arriving on screen: an immediate start and a soft landing.
    static let enter = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.18)
    /// Arrivals start near full size and never grow from nothing; departures only fade.
    static var arrival: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity)
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    /// Animates changes of `value`, and stays still when Reduce Motion is on.
    func motion<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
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

    static func degrees(_ celsius: Double?, in unit: TemperatureUnit) -> String {
        guard let celsius, celsius.isFinite else { return missing }
        return String(format: "%.0f°", unit.display(celsius))
    }

    /// The warmest and coolest readings in the recent history, like a day's high and low.
    static func highLow(_ samples: [TelemetrySample], in unit: TemperatureUnit) -> String? {
        let readings = samples.compactMap(\.temperature).filter(\.isFinite)
        guard let low = readings.min(), let high = readings.max() else { return nil }
        return L10n.tr("H:%@ L:%@", degrees(high, in: unit) as NSString, degrees(low, in: unit) as NSString)
    }

    static func speedHighLow(_ samples: [TelemetrySample]) -> String? {
        let readings = samples.compactMap(\.rpm).filter(\.isFinite)
        guard let low = readings.min(), let high = readings.max() else { return nil }
        return L10n.tr("H:%@ L:%@", rpm(high) as NSString, rpm(low) as NSString)
    }

    static func temperatureSeries(_ samples: [TelemetrySample]) -> [SparklinePoint] {
        samples.compactMap { sample in sample.temperature.map { SparklinePoint(time: sample.time, value: $0) } }
    }

    static func speedSeries(_ samples: [TelemetrySample]) -> [SparklinePoint] {
        samples.compactMap { sample in sample.rpm.map { SparklinePoint(time: sample.time, value: $0) } }
    }

    /// A scrubbed reading with the moment it was taken.
    static func stamped(_ reading: String, at time: Date, locale: Locale) -> String {
        "\(reading) · \(time.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(locale)))"
    }

    static func thermalSymbol(_ state: String) -> String {
        switch state {
        case "nominal": "thermometer.low"
        case "fair": "thermometer.medium"
        default: "thermometer.high"
        }
    }
}

private struct GaugeArc: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(135),
            endAngle: .degrees(135 + 270 * min(1, max(0, fraction))),
            clockwise: false
        )
        return path
    }
}

/// A 270° ring gauge around its content. `marker` shows a requested target on the same scale.
struct ArcGauge<Center: View>: View {
    let fraction: Double?
    var marker: Double?
    var lineWidth: CGFloat = 3.5
    @ViewBuilder let center: Center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            GaugeArc(fraction: 1)
                .stroke(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            GaugeArc(fraction: fraction ?? 0)
                .stroke(Color.white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .opacity(fraction == nil ? 0 : 1)
                .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: fraction)
            if let marker {
                GeometryReader { geometry in
                    // Turning about the centre keeps the target on the arc while it travels with the fill.
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 2, height: lineWidth + 5)
                        .offset(y: -min(geometry.size.width, geometry.size.height) / 2)
                        .rotationEffect(.degrees(270 * min(1, max(0, marker)) - 135))
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: marker)
                }
            }
            center
        }
        .padding(lineWidth / 2 + 2.5)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A rotor that turns faster as the fan nears its top speed, and rests when the fan does.
struct FanRotor: View {
    let fraction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = SpinClock()

    @MainActor private final class SpinClock {
        private var angle = 0.0
        private var last: Date?

        func angle(at date: Date, turnsPerSecond: Double) -> Double {
            // A long pause must not turn into one large jump.
            let elapsed = min(0.1, max(0, last.map(date.timeIntervalSince) ?? 0))
            last = date
            angle = (angle + elapsed * turnsPerSecond * 360).truncatingRemainder(dividingBy: 360)
            return angle
        }
    }

    var body: some View {
        let turnsPerSecond = fraction.map { $0 > 0 ? 0.25 + $0 * 1.25 : 0 } ?? 0
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: turnsPerSecond == 0 || reduceMotion)) { context in
            GeometryReader { geometry in
                Image(systemName: "fan.fill")
                    .resizable()
                    .scaledToFit()
                    .rotationEffect(.degrees(clock.angle(at: context.date, turnsPerSecond: turnsPerSecond)))
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .foregroundStyle(Color.white.opacity(fraction == nil ? 0.4 : 0.92))
        .accessibilityHidden(true)
    }
}

/// One fan as a card: measured speed, supported range, and how hard it is working.
/// Given `history`, the card widens to carry the fan's recent speed as well.
struct FanTile: View {
    let fan: FanReading
    var history: [TelemetrySample]?
    /// Cards in a fixed-height row stretch to match their neighbours.
    var fillsHeight = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var scrub: SparklinePoint?

    var body: some View {
        let speed = FanlineReading.rpm(fan.actualRPM)
        let range = "\(FanlineReading.rpm(fan.minRPM))–\(FanlineReading.rpm(fan.maxRPM))"
        VStack(alignment: .leading, spacing: 7) {
            TileHeader(title: FanlineReading.name(of: fan), systemImage: "wind")
            HStack(spacing: 9) {
                ArcGauge(fraction: FanlineReading.fraction(of: fan), marker: FanlineReading.targetFraction(of: fan)) {
                    FanRotor(fraction: FanlineReading.fraction(of: fan)).padding(8)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Text(speed)
                        .font(FanlineType.numeral(20, weight: .regular))
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: speed)
                    Text(L10n.tr("RPM"))
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(Ink.secondary)
                }
                .fixedSize(horizontal: history != nil, vertical: false)
                if let history {
                    Sparkline(points: FanlineReading.speedSeries(history), window: AppStore.historyWindow, scrub: $scrub)
                        .frame(height: 36)
                        .padding(.leading, 6)
                } else {
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 8) {
                Text(range)
                    .foregroundStyle(Ink.tertiary)
                if let history {
                    Spacer(minLength: 0)
                    Text(scrub.map { FanlineReading.stamped(FanlineReading.rpm($0.value), at: $0.time, locale: locale) }
                         ?? FanlineReading.speedHighLow(history) ?? "")
                        .foregroundStyle(Ink.secondary)
                }
            }
            .font(.system(size: 10).monospacedDigit())
        }
        .lineLimit(1)
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .fanlineTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FanlineReading.name(of: fan))
        .accessibilityValue("\(speed) \(L10n.tr("RPM")), \(range)")
    }
}

struct SparklinePoint: Equatable {
    let time: Date
    let value: Double
}

/// A recent series on a time axis; gaps in sampling stay proportional.
/// Resting the pointer on it reports the reading at that moment through `scrub`.
struct Sparkline: View {
    let points: [SparklinePoint]
    let window: TimeInterval
    @Binding var scrub: SparklinePoint?

    var body: some View {
        GeometryReader { geometry in
            let plotted = plot(in: geometry.size)
            let scrubbed = scrub.flatMap { target in points.firstIndex(of: target) }.map { plotted[$0] }
            ZStack {
                if plotted.count > 1, let first = plotted.first, let last = plotted.last {
                    Path { path in
                        path.addLines(plotted)
                        path.addLine(to: CGPoint(x: last.x, y: geometry.size.height))
                        path.addLine(to: CGPoint(x: first.x, y: geometry.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Color.white.opacity(0.24), Color.white.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { $0.addLines(plotted) }
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: geometry.size.height / 2))
                        path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height / 2))
                    }
                    .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                if let scrubbed {
                    Path { path in
                        path.move(to: CGPoint(x: scrubbed.x, y: 0))
                        path.addLine(to: CGPoint(x: scrubbed.x, y: geometry.size.height))
                    }
                    .stroke(Color.white.opacity(0.4), lineWidth: 1)
                }
                if let mark = scrubbed ?? plotted.last {
                    Circle().fill(Color.white).frame(width: 5, height: 5).position(mark)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    scrub = plotted.indices.min { abs(plotted[$0].x - location.x) < abs(plotted[$1].x - location.x) }
                        .map { points[$0] }
                case .ended:
                    scrub = nil
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func plot(in size: CGSize) -> [CGPoint] {
        guard let low = points.map(\.value).min(), let high = points.map(\.value).max(),
              let latest = points.last?.time, size.width > 0, size.height > 6 else { return [] }
        let span = max(1, high - low)
        return points.map { point in
            let age = latest.timeIntervalSince(point.time)
            let level = high == low ? 0.5 : (point.value - low) / span
            return CGPoint(x: size.width - 3 - CGFloat(min(1, max(0, age / window))) * (size.width - 3),
                           y: 3 + CGFloat(1 - level) * (size.height - 6))
        }
    }
}
