import SwiftUI

/// The live temperature sets the backdrop, the way sky conditions do in Weather.
enum ThermalAtmosphere {
    private struct Stop {
        let celsius: Double
        let top: SIMD3<Double>
        let bottom: SIMD3<Double>
    }

    private static let stops = [
        // Clear sky, blue hour, dusk, sunset, ember: the hue passes through violet so no step turns grey.
        Stop(celsius: 35, top: rgb(0x10, 0x3C, 0x86), bottom: rgb(0x2E, 0x84, 0xC8)),
        Stop(celsius: 50, top: rgb(0x12, 0x33, 0x82), bottom: rgb(0x3E, 0x7A, 0xCC)),
        Stop(celsius: 62, top: rgb(0x20, 0x27, 0x7A), bottom: rgb(0x72, 0x6C, 0xC2)),
        Stop(celsius: 74, top: rgb(0x36, 0x20, 0x70), bottom: rgb(0xB6, 0x62, 0x84)),
        Stop(celsius: 86, top: rgb(0x52, 0x1E, 0x5C), bottom: rgb(0xCE, 0x60, 0x40)),
        Stop(celsius: 100, top: rgb(0x66, 0x16, 0x26), bottom: rgb(0xC8, 0x46, 0x24))
    ]
    private static let idle = (top: rgb(0x26, 0x2E, 0x3C), bottom: rgb(0x4A, 0x56, 0x68))

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> SIMD3<Double> {
        SIMD3(red, green, blue) / 255
    }

    /// A working window keeps the sky as a tint over near-black instead of at full strength.
    private static let dusk = rgb(0x11, 0x14, 0x1A)
    private static let duskShare = 0.62

    static func colors(for celsius: Double?, muted: Bool = false) -> [Color] {
        let pair = sky(for: celsius)
        return [pair.top, pair.bottom].map { value in
            let shown = muted ? value + (dusk - value) * duskShare : value
            return Color(red: shown.x, green: shown.y, blue: shown.z)
        }
    }

    private static func sky(for celsius: Double?) -> (top: SIMD3<Double>, bottom: SIMD3<Double>) {
        guard let celsius, celsius.isFinite, let first = stops.first, let last = stops.last else { return idle }
        if celsius <= first.celsius { return (first.top, first.bottom) }
        if celsius >= last.celsius { return (last.top, last.bottom) }
        let upper = stops.firstIndex { $0.celsius >= celsius } ?? stops.count - 1
        let low = stops[upper - 1]
        let high = stops[upper]
        let amount = (celsius - low.celsius) / (high.celsius - low.celsius)
        return (low.top + (high.top - low.top) * amount, low.bottom + (high.bottom - low.bottom) * amount)
    }
}

/// Cool-to-hot colours along the temperature axis shared by every curve.
enum ThermalSpectrum {
    static let range: ClosedRange<Double> = 20...110

    private static let stops: [(celsius: Double, value: SIMD3<Double>)] = [
        (20, SIMD3(0.36, 0.78, 1.00)),
        (45, SIMD3(0.33, 0.87, 0.68)),
        (62, SIMD3(0.98, 0.85, 0.34)),
        (80, SIMD3(1.00, 0.62, 0.26)),
        (100, SIMD3(1.00, 0.38, 0.33)),
        (110, SIMD3(1.00, 0.27, 0.42))
    ]

    /// Runs leading to trailing across a plot whose width spans `range`.
    static let gradient = LinearGradient(
        stops: stops.map { stop in
            Gradient.Stop(color: Color(red: stop.value.x, green: stop.value.y, blue: stop.value.z),
                          location: (stop.celsius - range.lowerBound) / (range.upperBound - range.lowerBound))
        },
        startPoint: .leading, endPoint: .trailing
    )

    static func color(at celsius: Double) -> Color {
        let clamped = min(range.upperBound, max(range.lowerBound, celsius))
        let upper = stops.firstIndex { $0.celsius >= clamped } ?? stops.count - 1
        guard upper > 0 else { return Color(red: stops[0].value.x, green: stops[0].value.y, blue: stops[0].value.z) }
        let low = stops[upper - 1]
        let high = stops[upper]
        let value = low.value + (high.value - low.value) * ((clamped - low.celsius) / (high.celsius - low.celsius))
        return Color(red: value.x, green: value.y, blue: value.z)
    }
}

struct AtmosphereBackdrop: View {
    let celsius: Double?
    var muted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LinearGradient(colors: ThermalAtmosphere.colors(for: celsius, muted: muted), startPoint: .top, endPoint: .bottom)
            .animation(reduceMotion ? nil : .smooth(duration: 1.2), value: celsius)
            .accessibilityHidden(true)
    }
}

/// Text tones for content drawn over the atmosphere.
enum Ink {
    static let secondary = Color.white.opacity(0.68)
    static let tertiary = Color.white.opacity(0.48)
    static let hairline = Color.white.opacity(0.12)
    /// Marks whatever is running right now.
    static let live = Color(red: 0.36, green: 0.92, blue: 0.56)
    /// Red reads as mud on the warmer backdrops; errors use a pale coral instead.
    static let warning = Color(red: 1, green: 0.76, blue: 0.71)
}

/// A translucent card on the atmosphere; a `well` sits one tone deeper.
struct FanlineTile: ViewModifier {
    var cornerRadius: CGFloat = 14
    var well = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.fanlineAtmosphereMuted) private var muted

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // Over the muted sky a card lifts toward white; only the well still sinks.
        let fill = well ? Color.black.opacity(muted ? 0.24 : 0.26) : (muted ? Color.white.opacity(0.055) : Color.black.opacity(0.16))
        content
            .background(fill, in: shape)
            .overlay {
                shape.strokeBorder(Ink.hairline, lineWidth: 1 / displayScale)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func fanlineTile(cornerRadius: CGFloat = 14, well: Bool = false) -> some View {
        modifier(FanlineTile(cornerRadius: cornerRadius, well: well))
    }

    /// Atmosphere surfaces carry white content whatever the system appearance.
    func fanlineAtmosphere(_ celsius: Double?, muted: Bool = false) -> some View {
        environment(\.fanlineAtmosphere, true)
            .environment(\.fanlineAtmosphereMuted, muted)
            .environment(\.colorScheme, .dark)
            .background { AtmosphereBackdrop(celsius: celsius, muted: muted).ignoresSafeArea() }
            .background(DarkWindowAppearance())
    }

    /// The same atmosphere cut to a shape, for a surface that draws its own outline.
    func fanlineAtmosphere<Outline: Shape>(_ celsius: Double?, in outline: Outline) -> some View {
        environment(\.fanlineAtmosphere, true)
            .environment(\.colorScheme, .dark)
            .background { AtmosphereBackdrop(celsius: celsius).clipShape(outline) }
            .overlay { outline.stroke(Color.white.opacity(0.16), lineWidth: 1).allowsHitTesting(false) }
            .clipShape(outline)
            .background(DarkWindowAppearance())
    }

    /// Sheets and popovers raised from the atmosphere keep its dark appearance on standard chrome.
    func fanlineAtmosphereOverlay() -> some View {
        environment(\.fanlineAtmosphere, false)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Color.primary)
            .background(DarkWindowAppearance())
    }
}

/// A rounded panel with a pointer on its top edge, aimed at the status item it hangs from.
struct MenuPanelShape: Shape {
    /// The pointer's tip, measured from the leading edge; `nil` leaves a plain rounded panel.
    var arrowX: CGFloat?
    static let arrowSize = CGSize(width: 18, height: 8)
    static let cornerRadius: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        guard let arrowX else {
            return Path(roundedRect: rect, cornerRadius: Self.cornerRadius, style: .continuous)
        }
        let body = CGRect(x: rect.minX, y: rect.minY + Self.arrowSize.height,
                          width: rect.width, height: max(0, rect.height - Self.arrowSize.height))
        let half = Self.arrowSize.width / 2
        let reach = Self.cornerRadius + half + 2
        let tip = min(max(rect.minX + arrowX, body.minX + reach), body.maxX - reach)
        var arrow = Path()
        // The base dips into the panel so the two outlines merge without a seam.
        arrow.move(to: CGPoint(x: tip - half, y: body.minY + 1))
        arrow.addLine(to: CGPoint(x: tip - half, y: body.minY))
        arrow.addArc(tangent1End: CGPoint(x: tip, y: rect.minY), tangent2End: CGPoint(x: tip + half, y: body.minY), radius: 2.5)
        arrow.addLine(to: CGPoint(x: tip + half, y: body.minY))
        arrow.addLine(to: CGPoint(x: tip + half, y: body.minY + 1))
        arrow.closeSubpath()
        return Path(roundedRect: body, cornerRadius: Self.cornerRadius, style: .continuous).union(arrow)
    }
}

struct TileHeader: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 13)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.3)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(Ink.secondary)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct FanlineAtmosphereKey: EnvironmentKey {
    static let defaultValue = false
}

private struct FanlineAtmosphereMutedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True where controls sit on the temperature backdrop instead of window chrome.
    var fanlineAtmosphere: Bool {
        get { self[FanlineAtmosphereKey.self] }
        set { self[FanlineAtmosphereKey.self] = newValue }
    }

    var fanlineAtmosphereMuted: Bool {
        get { self[FanlineAtmosphereMutedKey.self] }
        set { self[FanlineAtmosphereMutedKey.self] = newValue }
    }
}

/// AppKit-backed text editing, menus and popovers follow the window, not the SwiftUI environment.
private struct DarkWindowAppearance: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { AppearanceView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class AppearanceView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
