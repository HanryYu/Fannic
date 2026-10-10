import SwiftUI
import FanlineCore

struct CurveChart: View {
    @Bindable var store: AppStore
    @FocusState private var focused: Bool
    @State private var hoveredPointID: UUID?
    @State private var draggingPointID: UUID?
    @State private var insertionError: String?

    private var highlightedPoint: CurvePoint? {
        let id = draggingPointID ?? hoveredPointID ?? (focused ? store.selectedPointID : nil)
        return store.profile.points.first { $0.id == id }
    }

    // Keep axes steady while dragging; both editing modes use the same domain.
    private let temperatureRange: ClosedRange<Double> = 20...110
    private let maximumRPM: Double = 10_000

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: max(1, geometry.size.width - 72), height: max(1, geometry.size.height - 74))
            let transform = PlotTransform(size: size, temperatures: temperatureRange, maximumRPM: maximumRPM)
            ZStack(alignment: .topLeading) {
                Text(L10n.tr("Fan speed (RPM)")).font(.caption).foregroundStyle(.secondary).offset(x: 0, y: 0)
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture(count: 2, coordinateSpace: .named("curvePlot"))
                            .exclusively(before: SpatialTapGesture(count: 1))
                            .onEnded { value in
                                switch value {
                                case .first(let tap): addPoint(at: tap.location, using: transform)
                                case .second: focused = false; insertionError = nil
                                }
                            })
                    grid(transform)
                    curve(transform)
                    if let point = highlightedPoint {
                        selectionGuides(for: point, in: transform)
                        Circle()
                            .fill(Color.accentColor.opacity(0.13))
                            .frame(width: 31, height: 31)
                            .position(transform.position(point))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        Circle()
                            .stroke(Color.accentColor.opacity(0.36), lineWidth: 1)
                            .frame(width: 23, height: 23)
                            .position(transform.position(point))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    ForEach(store.profile.points) { point in
                        let position = transform.position(point)
                        let selected = highlightedPoint?.id == point.id
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: selected ? 16 : 11, height: selected ? 16 : 11)
                            .overlay(Circle().stroke(.background, lineWidth: selected ? 3 : 2))
                            .padding(9)
                            .contentShape(Circle())
                            .position(position)
                            .onTapGesture { store.selectedPointID = point.id; focused = true; insertionError = nil }
                            .onHover { inside in
                                if inside { hoveredPointID = point.id }
                                else if hoveredPointID == point.id { hoveredPointID = nil }
                            }
                            .contextMenu {
                                Button(L10n.tr("Delete point"), role: .destructive) { removePoint(point.id) }
                                    .disabled(store.profile.points.count <= 2)
                            }
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("curvePlot"))
                                .onChanged { value in
                                    focused = true
                                    draggingPointID = point.id
                                    insertionError = nil
                                    store.movePoint(point.id, temperature: transform.temperature(value.location.x), rpm: transform.rpm(value.location.y))
                                }
                                .onEnded { _ in draggingPointID = nil; store.persist() })
                            .accessibilityElement()
                            .accessibilityLabel(L10n.tr("Curve point, %d degrees Celsius, %d RPM", Int(point.temperature), Int(point.rpm)))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { store.selectedPointID = point.id; focused = true }
                            .accessibilityAction(named: Text(L10n.tr("Delete point"))) { removePoint(point.id) }
                    }
                    if let point = highlightedPoint {
                        let position = transform.position(point)
                        let tooltipX = min(size.width - 72, max(72, position.x))
                        let tooltipY = position.y < 64 ? position.y + 38 : position.y - 38
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                                Text("\(store.preferences.temperatureUnit.display(point.temperature), specifier: "%.0f")\(store.preferences.temperatureUnit.symbol)")
                                    .foregroundStyle(.primary)
                            }
                            HStack(spacing: 4) {
                                Text(Int(point.rpm).formatted()).foregroundStyle(.primary)
                                Text(L10n.tr("RPM")).foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                        .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
                        .fixedSize()
                        .position(x: tooltipX, y: tooltipY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .frame(width: size.width, height: size.height)
                .coordinateSpace(name: "curvePlot")
                .offset(x: 64, y: 26)
                Text(L10n.tr("Temperature (%@)", store.preferences.temperatureUnit.symbol as NSString))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: size.width)
                    .offset(x: 64, y: geometry.size.height - 12)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let insertionError {
                Text(insertionError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .allowsHitTesting(false)
            }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onChange(of: store.selectedProfileID) { _, _ in
            hoveredPointID = nil
            draggingPointID = nil
            insertionError = nil
            focused = false
        }
        .onDeleteCommand {
            if let point = store.selectedPoint { removePoint(point.id) }
        }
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

    private func addPoint(at location: CGPoint, using transform: PlotTransform) {
        guard store.profile.points.count < 12 else {
            insertionError = L10n.tr("A curve can contain up to 12 points.")
            return
        }
        let temperature = min(110, max(20, transform.temperature(location.x).rounded()))
        guard !store.profile.points.contains(where: { abs($0.temperature - temperature) < 1 }) else {
            insertionError = L10n.tr("Choose a different temperature for the new point.")
            return
        }
        let lower = store.profile.points.last(where: { $0.temperature < temperature })?.rpm ?? 0
        let upper = store.profile.points.first(where: { $0.temperature > temperature })?.rpm ?? 10_000
        let rpm = min(upper, max(lower, (transform.rpm(location.y) / 50).rounded() * 50))
        do {
            let id = try store.insertPoint(temperature: temperature, rpm: rpm)
            store.selectedPointID = id
            focused = true
            insertionError = nil
        } catch { insertionError = error.localizedDescription }
    }

    private func removePoint(_ id: UUID) {
        guard store.profile.points.count > 2 else { return }
        do {
            try store.removePoint(id: id)
            if hoveredPointID == id { hoveredPointID = nil }
            insertionError = nil
        } catch { insertionError = error.localizedDescription }
    }

    private func grid(_ transform: PlotTransform) -> some View {
        let majorRPMs = Array(stride(from: 0.0, through: maximumRPM, by: 1000))
        let minorRPMs = Array(stride(from: 500.0, through: maximumRPM, by: 1000))
        let majorTemperatures = Array(stride(from: ceil(temperatureRange.lowerBound / 10) * 10, through: temperatureRange.upperBound, by: 10))
        let minorTemperatures = Array(stride(from: ceil(temperatureRange.lowerBound / 5) * 5, through: temperatureRange.upperBound, by: 5))
            .filter { Int($0.rounded()) % 10 != 0 }

        return ZStack(alignment: .topLeading) {
            ForEach(minorRPMs, id: \.self) { rpm in
                let y = transform.position(CurvePoint(temperature: temperatureRange.lowerBound, rpm: rpm)).y
                Path { path in path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: transform.size.width, y: y)) }
                    .stroke(Color.primary.opacity(0.025), lineWidth: 1)
            }
            ForEach(majorRPMs, id: \.self) { rpm in
                let y = transform.position(CurvePoint(temperature: temperatureRange.lowerBound, rpm: rpm)).y
                Path { path in path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: transform.size.width, y: y)) }
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                Text(Int(rpm).formatted()).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .trailing).position(x: -34, y: y)
            }
            ForEach(minorTemperatures, id: \.self) { temperature in
                let x = transform.position(CurvePoint(temperature: temperature, rpm: 0)).x
                Path { path in path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: transform.size.height)) }
                    .stroke(Color.primary.opacity(0.025), lineWidth: 1)
            }
            ForEach(majorTemperatures, id: \.self) { temperature in
                let x = transform.position(CurvePoint(temperature: temperature, rpm: 0)).x
                Path { path in path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: transform.size.height)) }
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                Text("\(store.preferences.temperatureUnit.display(temperature), specifier: "%.0f")")
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .position(x: x, y: transform.size.height + 17)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }

    private func selectionGuides(for point: CurvePoint, in transform: PlotTransform) -> some View {
        let position = transform.position(point)
        return Path { path in
            path.move(to: CGPoint(x: 0, y: position.y))
            path.addLine(to: position)
            path.move(to: position)
            path.addLine(to: CGPoint(x: position.x, y: transform.size.height))
        }
        .stroke(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
            }.fill(LinearGradient(
                colors: [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0.015)],
                startPoint: .top,
                endPoint: .bottom
            ))
            Path { path in path.addLines(points) }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true).allowsHitTesting(false)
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
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
