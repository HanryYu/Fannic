import SwiftUI
import FanlineCore

/// Pointer targeting for the curve editor, independent of view layout.
enum CurveHitTest {
    static let radius: CGFloat = 14

    /// The closest candidate within `radius`, so neighbouring points never shadow each other.
    static func nearest(_ candidates: [(id: UUID, position: CGPoint)], to location: CGPoint, within radius: CGFloat = radius) -> UUID? {
        candidates
            .map { (id: $0.id, distance: hypot($0.position.x - location.x, $0.position.y - location.y)) }
            .filter { $0.distance <= radius }
            .min { $0.distance < $1.distance }?
            .id
    }
}

struct CurveChart: View {
    @Bindable var store: AppStore
    @FocusState private var focused: Bool
    @State private var hoveredPointID: UUID?
    @State private var contextTarget = ContextTarget()
    @State private var drag: PointDrag?
    @State private var lastEmptyClick: EmptyClick?
    @State private var insertionError: String?

    private struct PointDrag {
        let pointID: UUID?
        /// Keeps the point under the cursor where it was grabbed.
        let grabOffset: CGSize
        var moved = false
    }

    private struct EmptyClick {
        let time: Date
        let location: CGPoint
    }

    /// Where the pointer last rested; a secondary click always follows a hover there.
    private struct ContextTarget {
        var pointID: UUID?
        var location = CGPoint.zero
    }

    // Keep axes steady while dragging; both editing modes use the same domain.
    private let temperatureRange = ThermalSpectrum.range
    private let maximumRPM: Double = 10_000
    private let plotOrigin = CGPoint(x: 64, y: 34)

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: max(1, geometry.size.width - plotOrigin.x - 8), height: max(1, geometry.size.height - plotOrigin.y - 48))
            let transform = PlotTransform(size: size, temperatures: temperatureRange, maximumRPM: maximumRPM)
            let emphasizedID = drag?.pointID ?? hoveredPointID
            ZStack(alignment: .topLeading) {
                Text(L10n.tr("Fan speed (RPM)"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(height: 24)
                ZStack(alignment: .topLeading) {
                    pointerSurface(transform)
                    grid(transform)
                    liveGuide(transform)
                    curve(transform)
                    if let point = store.selectedPoint { selectionGuides(for: point, in: transform) }
                    liveMarker(transform)
                    ForEach(Array(store.profile.points.enumerated()), id: \.element.id) { index, point in
                        pointMark(point, index: index, selected: store.selectedPointID == point.id, emphasized: emphasizedID == point.id)
                            .position(transform.position(point))
                    }
                    // The readout already covers the selected point unless it is being dragged.
                    if let point = store.profile.points.first(where: { $0.id == emphasizedID }),
                       drag?.moved == true || point.id != store.selectedPointID {
                        tooltip(for: point, in: transform)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .coordinateSpace(name: "curvePlot")
                .offset(x: plotOrigin.x, y: plotOrigin.y)
                Text(L10n.tr("Temperature (%@)", store.preferences.temperatureUnit.symbol as NSString))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: size.width)
                    .offset(x: plotOrigin.x, y: geometry.size.height - 14)
            }
        }
        .overlay(alignment: .topTrailing) {
            readout
                .padding(.trailing, 8)
                // Moving between points swaps the values in place; only arrival and departure move.
                .motion(FanlineMotion.enter, value: store.selectedPointID == nil)
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onChange(of: store.selectedProfileID) { _, _ in
            hoveredPointID = nil
            contextTarget = ContextTarget()
            drag = nil
            lastEmptyClick = nil
            insertionError = nil
            focused = false
        }
        .onDeleteCommand {
            if let point = store.selectedPoint { removePoint(point.id) }
        }
        .onMoveCommand { direction in
            switch direction {
            case .left: nudgeSelectedPoint(temperature: -1)
            case .right: nudgeSelectedPoint(temperature: 1)
            case .up: nudgeSelectedPoint(rpm: 50)
            case .down: nudgeSelectedPoint(rpm: -50)
            @unknown default: break
            }
        }
        // Arrows held with Shift or Option never reach onMoveCommand: Shift takes larger steps, Option walks between points.
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            if press.modifiers.contains(.option) {
                switch press.key {
                case .leftArrow: store.selectAdjacentPoint(-1)
                case .rightArrow: store.selectAdjacentPoint(1)
                default: return .ignored
                }
                return .handled
            }
            guard press.modifiers.contains(.shift), store.selectedPoint != nil else { return .ignored }
            switch press.key {
            case .leftArrow: nudgeSelectedPoint(temperature: -5)
            case .rightArrow: nudgeSelectedPoint(temperature: 5)
            case .upArrow: nudgeSelectedPoint(rpm: 250)
            case .downArrow: nudgeSelectedPoint(rpm: -250)
            default: return .ignored
            }
            return .handled
        }
    }

    private func nudgeSelectedPoint(temperature: Double = 0, rpm: Double = 0) {
        guard let point = store.selectedPoint else { return }
        store.movePoint(point.id, temperature: point.temperature + temperature, rpm: point.rpm + rpm, save: true)
    }

    /// One surface owns every pointer event, so selection never depends on
    /// how the individual marks are laid out or stacked.
    private func pointerSurface(_ transform: PlotTransform) -> some View {
        let margin = CurveHitTest.radius
        return Color.clear
            .frame(width: transform.size.width + margin * 2, height: transform.size.height + margin * 2)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .named("curvePlot")) { phase in
                switch phase {
                case .active(let location):
                    let id = pointID(at: location, using: transform)
                    if drag == nil { hoveredPointID = id }
                    contextTarget = ContextTarget(pointID: id, location: location)
                case .ended:
                    hoveredPointID = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("curvePlot"))
                .onChanged { value in
                    if drag == nil { beginPress(at: value.startLocation, using: transform) }
                    guard var press = drag, let id = press.pointID else { return }
                    if !press.moved {
                        guard hypot(value.translation.width, value.translation.height) >= 2 else { return }
                        press.moved = true
                        drag = press
                    }
                    store.movePoint(id,
                                    temperature: transform.temperature(value.location.x + press.grabOffset.width),
                                    rpm: transform.rpm(value.location.y + press.grabOffset.height))
                }
                .onEnded { value in
                    guard let press = drag else { return }
                    drag = nil
                    if press.pointID != nil {
                        if press.moved { store.persist() }
                    } else if hypot(value.translation.width, value.translation.height) < 4 {
                        emptyClick(at: value.location, using: transform)
                    }
                })
            .contextMenu {
                if let id = contextTarget.pointID {
                    Button(L10n.tr("Delete point"), role: .destructive) { removePoint(id) }
                        .disabled(store.profile.points.count <= 2)
                } else {
                    Button(L10n.tr("Add point")) { addPoint(at: contextTarget.location, using: transform) }
                        .disabled(store.profile.points.count >= 12)
                }
            }
            .offset(x: -margin, y: -margin)
    }

    private func pointID(at location: CGPoint, using transform: PlotTransform) -> UUID? {
        CurveHitTest.nearest(store.profile.points.map { (id: $0.id, position: transform.position($0)) }, to: location)
    }

    private func beginPress(at location: CGPoint, using transform: PlotTransform) {
        focused = true
        insertionError = nil
        guard let id = pointID(at: location, using: transform),
              let point = store.profile.points.first(where: { $0.id == id }) else {
            drag = PointDrag(pointID: nil, grabOffset: .zero)
            return
        }
        let position = transform.position(point)
        drag = PointDrag(pointID: id, grabOffset: CGSize(width: position.x - location.x, height: position.y - location.y))
        store.selectedPointID = id
        hoveredPointID = id
        lastEmptyClick = nil
    }

    private func emptyClick(at location: CGPoint, using transform: PlotTransform) {
        let now = Date()
        if let previous = lastEmptyClick,
           now.timeIntervalSince(previous.time) <= NSEvent.doubleClickInterval,
           hypot(previous.location.x - location.x, previous.location.y - location.y) <= 6 {
            lastEmptyClick = nil
            addPoint(at: location, using: transform)
        } else {
            lastEmptyClick = EmptyClick(time: now, location: location)
            store.selectedPointID = nil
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
            if contextTarget.pointID == id { contextTarget.pointID = nil }
            insertionError = nil
        } catch { insertionError = error.localizedDescription }
    }

    private func pointMark(_ point: CurvePoint, index: Int, selected: Bool, emphasized: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(emphasized ? 0.16 : 0))
                .frame(width: 26, height: 26)
            Circle()
                .stroke(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5)
                .frame(width: 21, height: 21)
            Circle()
                .fill(ThermalSpectrum.color(at: point.temperature))
                .frame(width: selected || emphasized ? 12 : 10, height: selected || emphasized ? 12 : 10)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
        }
        .motion(FanlineMotion.feedback, value: selected)
        .motion(FanlineMotion.feedback, value: emphasized)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(L10n.tr("Curve point, %d degrees Celsius, %d RPM", Int(point.temperature), Int(point.rpm)))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { store.selectedPointID = point.id; focused = true }
        .accessibilityAction(named: Text(L10n.tr("Delete point"))) { removePoint(point.id) }
    }

    @ViewBuilder private var readout: some View {
        if let insertionError {
            Text(insertionError)
                .font(.system(size: 11))
                .foregroundStyle(Ink.warning)
                .frame(height: 24)
        } else if let point = store.selectedPoint,
                  let index = store.profile.points.firstIndex(where: { $0.id == point.id }) {
            let unit = store.preferences.temperatureUnit
            HStack(spacing: 9) {
                Text(L10n.tr("Point %d", index + 1))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("\(unit.display(point.temperature), specifier: "%.0f")\(unit.symbol)")
                Text(L10n.tr("%@ RPM", Int(point.rpm).formatted() as NSString))
                Button { removePoint(point.id) } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(store.profile.points.count <= 2)
                .help(L10n.tr("Delete point"))
                .accessibilityLabel(L10n.tr("Delete point"))
            }
            .font(FanlineType.numeral(11, weight: .medium))
            .padding(.leading, 10)
            .padding(.trailing, 3)
            .frame(height: 24)
            .background(Color.white.opacity(0.10), in: Capsule())
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)),
                removal: .opacity
            ))
        }
    }

    private func tooltip(for point: CurvePoint, in transform: PlotTransform) -> some View {
        let position = transform.position(point)
        let unit = store.preferences.temperatureUnit
        return HStack(spacing: 6) {
            Text("\(unit.display(point.temperature), specifier: "%.0f")\(unit.symbol)")
            Text(verbatim: "·").foregroundStyle(.tertiary)
            Text(L10n.tr("%@ RPM", Int(point.rpm).formatted() as NSString))
        }
        .font(FanlineType.numeral(11))
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Color(white: 0.10).opacity(0.94), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Ink.hairline, lineWidth: 1))
        .fixedSize()
        .position(x: min(transform.size.width - 62, max(62, position.x)),
                  y: position.y < 44 ? position.y + 30 : position.y - 30)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Gridlines sit on half-point offsets so each 1 pt line fills whole pixels.
    private func grid(_ transform: PlotTransform) -> some View {
        let majorRPMs = Array(stride(from: 0.0, through: maximumRPM, by: 1000))
        let majorTemperatures = Array(stride(from: ceil(temperatureRange.lowerBound / 10) * 10, through: temperatureRange.upperBound, by: 10))

        return ZStack(alignment: .topLeading) {
            ForEach(majorRPMs, id: \.self) { rpm in
                let y = transform.position(CurvePoint(temperature: temperatureRange.lowerBound, rpm: rpm)).y
                let lineY = min(transform.size.height - 0.5, floor(y) + 0.5)
                Path { path in path.move(to: CGPoint(x: 0, y: lineY)); path.addLine(to: CGPoint(x: transform.size.width, y: lineY)) }
                    .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                Text(Int(rpm).formatted()).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .trailing).position(x: -36, y: y)
            }
            ForEach(majorTemperatures, id: \.self) { temperature in
                let x = transform.x(temperature)
                let lineX = min(transform.size.width - 0.5, floor(x) + 0.5)
                Path { path in path.move(to: CGPoint(x: lineX, y: 0)); path.addLine(to: CGPoint(x: lineX, y: transform.size.height)) }
                    .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                Text("\(store.preferences.temperatureUnit.display(temperature), specifier: "%.0f")")
                    .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                    .position(x: x, y: transform.size.height + 15)
                    // The live temperature label takes this slot while it is nearby.
                    .opacity(liveTemperature.map { abs(transform.x($0) - x) < 30 } == true ? 0 : 1)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }

    private var liveTemperature: Double? {
        guard let temperature = store.snapshot?.temperature, temperatureRange.contains(temperature) else { return nil }
        return temperature
    }

    /// The machine's current temperature, drawn beneath the curve.
    @ViewBuilder private func liveGuide(_ transform: PlotTransform) -> some View {
        if let temperature = liveTemperature {
            Path { path in
                path.move(to: CGPoint(x: 0.5, y: 0))
                path.addLine(to: CGPoint(x: 0.5, y: transform.size.height))
            }
            .stroke(Color.primary.opacity(0.34), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            .frame(width: 1, height: transform.size.height)
            .offset(x: transform.x(temperature) - 0.5)
            // The guide, dot and label travel together when a new reading arrives.
            .motion(.easeInOut(duration: 0.3), value: temperature)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Where this curve would run the fans right now, with its axis label.
    @ViewBuilder private func liveMarker(_ transform: PlotTransform) -> some View {
        if let temperature = liveTemperature {
            let position = transform.position(CurvePoint(temperature: temperature, rpm: store.profile.rpm(at: temperature)))
            Group {
                Circle()
                    .fill(Color.white)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 1.5))
                    .position(position)
                Text(store.currentTemperature)
                    .font(FanlineType.numeral(10))
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    .padding(.horizontal, 5)
                    .frame(height: 16)
                    .background(Color.primary.opacity(0.86), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .fixedSize()
                    .position(x: position.x, y: transform.size.height + 15)
            }
            .motion(.easeInOut(duration: 0.3), value: temperature)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func selectionGuides(for point: CurvePoint, in transform: PlotTransform) -> some View {
        let position = transform.position(point)
        return Path { path in
            path.move(to: CGPoint(x: 0, y: position.y))
            path.addLine(to: position)
            path.move(to: position)
            path.addLine(to: CGPoint(x: position.x, y: transform.size.height))
        }
        .stroke(Color.white.opacity(0.42), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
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
            }
            .fill(LinearGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0.01)],
                                 startPoint: .top, endPoint: .bottom))
            // The plot spans the spectrum's range, so each stretch takes the colour of its temperature.
            Path { path in path.addLines(points) }
                .stroke(ThermalSpectrum.gradient, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct PlotTransform {
    let size: CGSize
    let temperatures: ClosedRange<Double>
    let maximumRPM: Double
    func x(_ temperature: Double) -> CGFloat {
        (temperature - temperatures.lowerBound) / (temperatures.upperBound - temperatures.lowerBound) * size.width
    }
    func position(_ point: CurvePoint) -> CGPoint {
        CGPoint(x: x(point.temperature), y: (1 - point.rpm / maximumRPM) * size.height)
    }
    func temperature(_ x: Double) -> Double { temperatures.lowerBound + x / size.width * (temperatures.upperBound - temperatures.lowerBound) }
    func rpm(_ y: Double) -> Double { min(10_000, max(0, (1 - y / size.height) * maximumRPM)) }
}

/// A profile's shape at a glance; `marker` places the live temperature on it.
struct CurveThumbnail: View {
    let profile: FanProfile
    var selected = false
    var marker: Double?

    var body: some View {
        GeometryReader { geometry in
            let maxRPM = max(6000, profile.points.map(\.rpm).max() ?? 6000)
            let place = { (temperature: Double, rpm: Double) in
                CGPoint(x: 1.5 + min(1, max(0, (temperature - 20) / 90)) * (geometry.size.width - 3),
                        y: (1 - rpm / maxRPM) * (geometry.size.height - 5) + 2.5)
            }
            let points = profile.points.map { place($0.temperature, $0.rpm) }
            Path { path in
                guard let first = points.first, let last = points.last else { return }
                // Speeds hold flat outside the outermost points, as the controller does.
                path.move(to: CGPoint(x: 1.5, y: first.y))
                path.addLines(points)
                path.addLine(to: CGPoint(x: geometry.size.width - 1.5, y: last.y))
            }
            .stroke(selected ? AnyShapeStyle(ThermalSpectrum.gradient) : AnyShapeStyle(Color.white.opacity(0.5)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            if let marker, marker.isFinite {
                Circle()
                    .fill(Color.white)
                    .frame(width: 5, height: 5)
                    .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                    .position(place(marker, profile.rpm(at: marker)))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
