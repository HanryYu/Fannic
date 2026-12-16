import AppKit
import Observation

/// Tracks the menu bar rotor's angular pace while the fans turn, pausing when the display is inactive.
@MainActor @Observable final class MenuBarIconAnimator {
    private(set) var step = 0
    private(set) var turnsPerSecond = 0.0
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var isDisplayOrSessionInactive = false
    @ObservationIgnored nonisolated(unsafe) private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored nonisolated(unsafe) private var distributedObservers: [NSObjectProtocol] = []
    private static let paceChangeThreshold = 0.02

    func attach(to store: AppStore) {
        self.store = store
        installLifecycleObservers()
        observe()
    }

    private func installLifecycleObservers() {
        guard workspaceObservers.isEmpty && distributedObservers.isEmpty else { return }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let inactiveNames: [Notification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        for name in inactiveNames {
            workspaceObservers.append(
                workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.setDisplayInactive(true)
                    }
                }
            )
        }
        let activeNames: [Notification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in activeNames {
            workspaceObservers.append(
                workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.setDisplayInactive(false)
                    }
                }
            )
        }
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.updatePace()
                }
            }
        )
        let distributedCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distributedCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.setDisplayInactive(true)
                }
            }
        )
        distributedObservers.append(
            distributedCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.setDisplayInactive(false)
                }
            }
        )
    }

    private func setDisplayInactive(_ inactive: Bool) {
        guard isDisplayOrSessionInactive != inactive else { return }
        isDisplayOrSessionInactive = inactive
        updatePace()
    }

    private func observe() {
        let computedPace = withObservationTracking {
            pace()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        applyPace(computedPace)
    }

    private func updatePace() {
        applyPace(pace())
    }

    private func applyPace(_ next: Double) {
        if next == 0 || turnsPerSecond == 0 || abs(next - turnsPerSecond) >= Self.paceChangeThreshold {
            if turnsPerSecond != next {
                turnsPerSecond = next
            }
        }
    }

    /// Far slower than the fan itself: fast enough to read as speed, slow enough not to strobe.
    private func pace() -> Double {
        guard !isDisplayOrSessionInactive,
              let store, store.preferences.animatesMenuBarIcon, store.preferences.appVisibility.showsMenuBar,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return 0 }
        let fractions = (store.snapshot?.fans ?? []).compactMap { fan -> Double? in
            guard fan.actualRPM.isFinite, fan.actualRPM > 0, fan.maxRPM.isFinite, fan.maxRPM > 0 else { return nil }
            return min(1, fan.actualRPM / fan.maxRPM)
        }
        guard let fastest = fractions.max() else { return 0 }
        return 0.12 + fastest * 0.38
    }

    deinit {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distributedCenter.removeObserver(observer)
        }
    }
}
