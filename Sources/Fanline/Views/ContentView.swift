import SwiftUI
import FanlineCore

enum CurveEditorMode: String, CaseIterable {
    case chart, table
}

struct ContentView: View {
    @Bindable var store: AppStore
    @State private var editorMode: CurveEditorMode = .chart
    @State private var tableDraft: CurveTableDraft

    init(store: AppStore, initialMode: CurveEditorMode = .chart, draft: CurveTableDraft = CurveTableDraft()) {
        self.store = store
        _editorMode = State(initialValue: initialMode)
        _tableDraft = State(initialValue: draft)
    }

    var body: some View {
        GeometryReader { _ in
            editor
        }
        .frame(minWidth: MainWindowLayout.width, minHeight: MainWindowLayout.height)
        .alert(L10n.tr("Fanline"), isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button(L10n.tr("OK")) { store.error = nil }
        } message: { Text(store.error ?? "") }
        .task { store.startMonitoring() }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ProfileStrip(store: store)
                    .frame(width: MainWindowLayout.sidebarWidth)
                    .background(.bar)
                Divider()
                VStack(spacing: 0) {
                    ProfileEditorHeader(store: store)
                        .padding(.horizontal, 24)
                        .padding(.top, 22)
                        .padding(.bottom, 18)
                    VStack(spacing: 12) {
                        VStack(spacing: 0) {
                            HStack {
                                Picker(L10n.tr("Edit mode"), selection: Binding(
                                    get: { editorMode },
                                    set: { mode in
                                        guard mode != editorMode else { return }
                                        if editorMode == .table && !tableDraft.commit(in: store) { return }
                                        guard ProfileEditCommit.send(for: store) else { return }
                                        editorMode = mode
                                    }
                                )) {
                                    Label(L10n.tr("Curve"), systemImage: "point.topleft.down.to.point.bottomright.curvepath").tag(CurveEditorMode.chart)
                                    Label(L10n.tr("Table"), systemImage: "tablecells").tag(CurveEditorMode.table)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .fixedSize()
                                .frame(width: 206, alignment: .leading)
                                Spacer()
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            Divider()
                            Group {
                                switch editorMode {
                                case .chart:
                                    CurveChart(store: store)
                                        .padding(18)
                                case .table:
                                    CurveTable(store: store, draft: tableDraft)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .background(.background, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
                        .shadow(color: .black.opacity(0.035), radius: 8, y: 3)
                        CurveContextBar(store: store, mode: editorMode)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
                    .frame(maxHeight: .infinity)
                    Divider()
                    ProfileControlBar(store: store)
                        .background(.bar)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            StatusBar(store: store).background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum MainWindowLayout {
    static let width: CGFloat = 960
    static let height: CGFloat = 640
    static let sidebarWidth: CGFloat = 196
}

private struct CurveContextBar: View {
    @Bindable var store: AppStore
    let mode: CurveEditorMode
    @State private var showHardware = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let warning = store.hardwareError {
                    Label(warning, systemImage: "exclamationmark.circle")
                        .lineLimit(2).help(warning)
                } else if let message = store.message {
                    Label(message, systemImage: "checkmark.circle")
                        .lineLimit(2).help(message)
                } else {
                    Text(mode == .chart ? L10n.tr("Drag points to adjust the curve. Double-click to add a point.") : L10n.tr("Edit values in each row, or add a new point."))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { showHardware.toggle() } label: {
                Label(L10n.tr("Sensor & limits"), systemImage: "info.circle")
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L10n.tr("Temperature source and supported fan speeds"))
            .popover(isPresented: $showHardware, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 14) {
                    Label(L10n.tr("Temperature source"), systemImage: "thermometer.medium")
                        .font(.system(size: 13, weight: .semibold))
                    Text((store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Detecting built-in thermal sensors…"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fans = store.snapshot?.fans, !fans.isEmpty {
                        Divider()
                        Text(L10n.tr("Hardware limits")).fontWeight(.semibold)
                        ForEach(fans, id: \.id) { fan in
                            HStack {
                                Text(fan.name)
                                Spacer()
                                Text(L10n.tr("%@–%@ RPM", Int(fan.minRPM).formatted() as NSString, Int(fan.maxRPM).formatted() as NSString))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .font(.system(size: 12))
                .padding(20)
                .frame(width: 330)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(minHeight: 28, alignment: .top)
    }
}

private struct StatusBar: View {
    @Bindable var store: AppStore
    var body: some View {
        HStack(spacing: 12) {
            Label(store.controlTitle, systemImage: store.overrideRPM == nil ? "fan" : "timer")
                .font(.system(size: 12, weight: .medium)).lineLimit(1)
            if let until = store.overrideUntil { Text(until, style: .timer).monospacedDigit().font(.caption).foregroundStyle(.secondary) }
            Divider().frame(height: 16)
            Label(store.currentTemperature, systemImage: "thermometer.medium").monospacedDigit().font(.system(size: 12))
            ForEach(store.snapshot?.fans ?? [], id: \.id) { fan in
                HStack(spacing: 5) {
                    Text(fan.name).foregroundStyle(.secondary)
                    Text(L10n.tr("%@ RPM", Int(fan.actualRPM).formatted() as NSString)).monospacedDigit()
                }.font(.system(size: 11))
            }
            Spacer(minLength: 0)
            Circle().fill(store.snapshot != nil ? Color.green : Color.secondary).frame(width: 6, height: 6)
            Text(store.snapshot != nil ? L10n.tr("Monitoring") : store.hardwareError == nil ? L10n.tr("Connecting…") : L10n.tr("Retrying…")).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
        }.padding(.horizontal, 20).frame(height: 42)
    }
}
