import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore

    var body: some View {
        GeometryReader { _ in
            editor
        }
        .frame(minWidth: MainWindowLayout.width, minHeight: MainWindowLayout.height)
        .alert("Fanline", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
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
                            CurveChart(store: store)
                                .frame(minHeight: 240)
                                .padding(18)
                            Divider()
                            PointInspector(store: store)
                                .background(.quaternary.opacity(0.35))
                        }
                        .background(.background, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
                        .shadow(color: .black.opacity(0.035), radius: 8, y: 3)
                        CurveContextBar(store: store)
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
                    Text("Drag a point to adjust, or enter values above.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { showHardware.toggle() } label: {
                Label("Sensor & limits", systemImage: "info.circle")
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Temperature source and supported fan speeds")
            .popover(isPresented: $showHardware, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Temperature source", systemImage: "thermometer.medium")
                        .font(.system(size: 13, weight: .semibold))
                    Text(store.snapshot?.temperatureSource ?? "Detecting built-in thermal sensors…")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fans = store.snapshot?.fans, !fans.isEmpty {
                        Divider()
                        Text("Hardware limits").fontWeight(.semibold)
                        ForEach(fans, id: \.id) { fan in
                            HStack {
                                Text(fan.name)
                                Spacer()
                                Text("\(Int(fan.minRPM).formatted())–\(Int(fan.maxRPM).formatted()) RPM")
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
                    Text("\(Int(fan.actualRPM).formatted()) RPM").monospacedDigit()
                }.font(.system(size: 11))
            }
            Spacer(minLength: 0)
            Circle().fill(store.snapshot != nil ? Color.green : Color.secondary).frame(width: 6, height: 6)
            Text(store.snapshot != nil ? "Monitoring" : store.hardwareError == nil ? "Connecting…" : "Retrying…").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
        }.padding(.horizontal, 20).frame(height: 42)
    }
}
