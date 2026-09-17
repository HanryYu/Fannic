import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            ProfileStrip(store: store)
            Divider()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Fan speed curve").font(.system(size: 21, weight: .semibold))
                            Text("Your cooling, point by point.").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(store.profile.points.count) points").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    CurveChart(store: store).frame(minHeight: 270)
                    if let warning = store.hardwareError {
                        Label(warning, systemImage: "info.circle")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    } else if let message = store.message {
                        Label(message, systemImage: "checkmark.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        Text("All profiles follow temperature. Use the menu bar for a temporary speed.")
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                PointInspector(store: store)
            }
            Divider()
            StatusBar(store: store)
        }
        .frame(minWidth: 900, minHeight: 620)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Label("Fanline", systemImage: "fan").font(.headline)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await store.restoreAutomatic() } } label: { Label("System Automatic", systemImage: "arrow.counterclockwise") }
                    .help("Restore Apple's automatic fan control").disabled(!store.helperConnected || store.isBusy)
                SettingsLink { Image(systemName: "gearshape") }.help("Settings (⌘,)")
            }
        }
        .alert("Fanline", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .task { store.startMonitoring() }
    }
}

private struct StatusBar: View {
    @Bindable var store: AppStore
    var body: some View {
        HStack(spacing: 20) {
            Label(store.controlTitle, systemImage: store.overrideRPM == nil ? "fan" : "timer")
                .font(.system(size: 12, weight: .medium)).lineLimit(1)
            if let until = store.overrideUntil {
                Text(until, style: .timer).monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }
            Divider().frame(height: 18)
            Label(store.currentTemperature, systemImage: "thermometer.medium").monospacedDigit().font(.system(size: 12))
            ForEach(store.snapshot?.fans ?? [], id: \.id) { fan in
                HStack(spacing: 5) {
                    Text(fan.name).foregroundStyle(.secondary)
                    Text("\(Int(fan.actualRPM).formatted()) RPM").monospacedDigit()
                }.font(.system(size: 11))
            }
            Spacer(minLength: 0)
            Circle().fill(store.helperConnected ? Color.green : Color.secondary.opacity(0.45)).frame(width: 6, height: 6)
            Text(store.helperConnected ? "Service connected" : "Read-only")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }.padding(.horizontal, 26).frame(height: 53)
    }
}
