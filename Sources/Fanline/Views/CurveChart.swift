import SwiftUI
import FanlineCore

struct CurveChart: View {
    @Bindable var store: AppStore
    @FocusState private var focused: Bool

    private var temperatureRange: ClosedRange<Double> {
        min(30, (store.profile.points.first?.temperature ?? 35) - 5)...max(100, store.profile.points.last?.temperature ?? 95)
    }
    private var maximumRPM: Double { ceil(store.speedLimit / 1000) * 1000 }

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: max(1, geometry.size.width - 62), height: max(1, geometry.size.height - 64))
            let transform = PlotTransform(size: size, temperatures: temperatureRange, maximumRPM: maximumRPM)
            ZStack(alignment: .topLeading) {
                Text("Fan speed (RPM)").font(.caption).foregroundStyle(.secondary).offset(x: 0, y: 0)
                ZStack(alignment: .topLeading) {
                    grid(transform)
                    curve(transform)
                    ForEach(store.profile.points) { point in
                        let position = transform.position(point)
                        let selected = store.selectedPointID == point.id
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: selected ? 16 : 11, height: selected ? 16 : 11)
                            .overlay(Circle().stroke(.background, lineWidth: selected ? 3 : 2))
                            .padding(9)
                            .contentShape(Circle())
                            .position(position)
                            .onTapGesture { store.selectedPointID = point.id; focused = true }
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("curvePlot"))
                                .onChanged { value in
                                    focused = true
                                    store.movePoint(point.id, temperature: transform.temperature(value.location.x), rpm: transform.rpm(value.location.y))
                                }
                                .onEnded { _ in store.persist() })
                            .accessibilityElement()
                            .accessibilityLabel("Curve point, \(Int(point.temperature)) degrees Celsius, \(Int(point.rpm)) RPM")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { store.selectedPointID = point.id }
                    }
                    if let point = store.selectedPoint {
                        let position = transform.position(point)
                        VStack(spacing: 2) {
                            Text("\(store.preferences.temperatureUnit.display(point.temperature), specifier: "%.0f")\(store.preferences.temperatureUnit.symbol)")
                            Text("\(Int(point.rpm).formatted()) RPM")
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.quaternary))
                        .position(x: min(size.width - 52, max(52, position.x)), y: max(28, position.y - 47))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .frame(width: size.width, height: size.height)
                .coordinateSpace(name: "curvePlot")
                .offset(x: 58, y: 26)
                Text("Temperature (\(store.preferences.temperatureUnit.symbol))")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: size.width)
                    .offset(x: 58, y: geometry.size.height - 12)
            }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { direction in
            guard let point = store.selectedPoint else { return }
            var temperature = point.temperature
            var rpm = point.rpm
            switch direction {
            case .left: temperature -= 1
            case .right: temperature += 1
            case .up: rpm += 50
            case .down: rpm -= 50
            @unknown default: break
            }
            store.movePoint(point.id, temperature: temperature, rpm: rpm, save: true)
        }
    }

    private func grid(_ transform: PlotTransform) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: 0.0, through: maximumRPM, by: 1000)), id: \.self) { rpm in
                let y = transform.position(CurvePoint(temperature: temperatureRange.lowerBound, rpm: rpm)).y
                Path { path in path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: transform.size.width, y: y)) }
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                Text(Int(rpm).formatted()).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing).position(x: -30, y: y)
            }
            ForEach(Array(stride(from: ceil(temperatureRange.lowerBound / 10) * 10, through: temperatureRange.upperBound, by: 10)), id: \.self) { temperature in
                let x = transform.position(CurvePoint(temperature: temperature, rpm: 0)).x
                Path { path in path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: transform.size.height)) }
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                Text("\(store.preferences.temperatureUnit.display(temperature), specifier: "%.0f")")
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .position(x: x, y: transform.size.height + 17)
            }
        }.accessibilityHidden(true)
    }

    private func curve(_ transform: PlotTransform) -> some View {
        let points = store.profile.points.map { transform.position($0) }
        return ZStack {
            Path { path in
                guard let first = points.first, let last = points.last else { return }
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                path.addLine(to: CGPoint(x: last.x, y: transform.size.height))
                path.addLine(to: CGPoint(x: first.x, y: transform.size.height))
                path.closeSubpath()
            }.fill(Color.accentColor.opacity(0.09))
            Path { path in path.addLines(points) }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}

private struct PlotTransform {
    let size: CGSize
    let temperatures: ClosedRange<Double>
    let maximumRPM: Double
    func position(_ point: CurvePoint) -> CGPoint {
        CGPoint(x: (point.temperature - temperatures.lowerBound) / (temperatures.upperBound - temperatures.lowerBound) * size.width,
                y: (1 - point.rpm / maximumRPM) * size.height)
    }
    func temperature(_ x: Double) -> Double { temperatures.lowerBound + x / size.width * (temperatures.upperBound - temperatures.lowerBound) }
    func rpm(_ y: Double) -> Double { min(10_000, max(0, (1 - y / size.height) * maximumRPM)) }
}

struct CurveThumbnail: View {
    let profile: FanProfile
    var selected = false
    var body: some View {
        GeometryReader { geometry in
            let maxRPM = max(6000, profile.points.map(\.rpm).max() ?? 6000)
            let points = profile.points.map { point in
                CGPoint(x: (point.temperature - 20) / 90 * geometry.size.width,
                        y: (1 - point.rpm / maxRPM) * (geometry.size.height - 6) + 3)
            }
            Path { $0.addLines(points) }.stroke(selected ? Color.accentColor : .secondary, lineWidth: 1.6)
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                Circle().fill(selected ? Color.accentColor : .secondary).frame(width: 4.5, height: 4.5).position(point)
            }
        }.accessibilityHidden(true)
    }
}
