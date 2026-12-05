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
        .foregroundStyle(Color.white)
        .fanlineAtmosphere(store.snapshot?.temperature, muted: true)
        .alert(L10n.tr("Fanline"), isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button(L10n.tr("OK")) { store.error = nil }
        } message: { Text(store.error ?? "") }
        .task { store.startMonitoring() }
    }

    private var editor: some View {
        HStack(spacing: 0) {
            ProfileStrip(store: store)
                .frame(width: MainWindowLayout.sidebarWidth)
                .background {
                    // The sidebar is the same sky, one tone deeper, and runs under the title bar.
                    Color.black.opacity(0.18)
                        .overlay(alignment: .trailing) { Ink.hairline.frame(width: 1) }
                        .ignoresSafeArea()
                }
            VStack(spacing: 10) {
                if let update = store.visibleAvailableUpdate {
                    UpdateAvailableBanner(store: store, update: update)
                }
                ProfileEditorHeader(store: store) { modePicker }
                    .padding(.bottom, 2)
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
                .fanlineTile(well: true)
                CurveContextBar(store: store, mode: editorMode)
                ControlDeck(store: store)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// One quiet line under the editor: what needs attention, else how to edit.
private struct CurveContextBar: View {
    @Bindable var store: AppStore
    let mode: CurveEditorMode

    var body: some View {
        Group {
            if let warning = store.hardwareError ?? store.controlSetupIssue ?? store.fallbackNotice {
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
        .font(.system(size: 11))
        .foregroundStyle(Ink.secondary)
        .padding(.horizontal, 2)
        .frame(minHeight: 16, alignment: .top)
    }
}


private struct UpdateAvailableBanner: View {
    @Bindable var store: AppStore
    let update: AppReleaseUpdate

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(L10n.tr("Fannic %@ is available.", update.version.description as NSString))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(L10n.tr("Update…")) {
                AppDelegate.shared?.showSettings(section: .about)
            }
            .buttonStyle(FanlineControlStyle(prominent: true))
            .controlSize(.small)
            if !store.updater.state.isBusy {
                Button {
                    store.dismissUpdateBanner()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Ink.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Dismiss"))
                .accessibilityLabel(L10n.tr("Dismiss"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .fanlineTile()
    }
}
