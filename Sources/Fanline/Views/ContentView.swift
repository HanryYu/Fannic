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
                VStack(spacing: 10) {
                    ProfileEditorHeader(store: store) { modePicker }
                        .padding(.bottom, 4)
                    Group {
                        switch editorMode {
                        case .chart:
                            CurveChart(store: store)
                                .padding(.horizontal, 14)
                                .padding(.top, 10)
                                .padding(.bottom, 14)
                        case .table:
                            CurveTable(store: store, draft: tableDraft)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fanlinePanel(cornerRadius: 12, well: true)
                    CurveContextBar(store: store, mode: editorMode)
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            ControlDeck(store: store).background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var modePicker: some View {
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
    }
}

enum MainWindowLayout {
    static let width: CGFloat = 960
    static let height: CGFloat = 640
    static let sidebarWidth: CGFloat = 204
}

private struct CurveContextBar: View {
    @Bindable var store: AppStore
    let mode: CurveEditorMode
    @State private var showHardware = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let warning = store.hardwareError ?? store.controlSetupIssue {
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
        .frame(minHeight: 16, alignment: .top)
    }
}
