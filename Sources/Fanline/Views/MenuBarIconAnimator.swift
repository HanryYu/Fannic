import AppKit
import Observation

/// Turns the menu bar rotor while the fans turn, at a pace that follows their speed.
@MainActor @Observable final class MenuBarIconAnimator {
    private(set) var step = 0
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var angle = 0.0
    @ObservationIgnored private var turnsPerSecond = 0.0
    private static let framesPerSecond = 15.0

    func attach(to store: AppStore) {
        self.store = store
        observe()
    }

    private func observe() {
        withObservationTracking {
            turnsPerSecond = pace()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if turnsPerSecond > 0, timer == nil {
            let timer = Timer(timeInterval: 1 / Self.framesPerSecond, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.advance() }
            }
            // Common modes keep the rotor turning while a menu is open.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if turnsPerSecond == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Far slower than the fan itself: fast enough to read as speed, slow enough not to strobe.
    private func pace() -> Double {
        guard let store, store.preferences.animatesMenuBarIcon, store.preferences.appVisibility.showsMenuBar,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return 0 }
        let fractions = (store.snapshot?.fans ?? []).compactMap { fan -> Double? in
            guard fan.actualRPM.isFinite, fan.actualRPM > 0, fan.maxRPM.isFinite, fan.maxRPM > 0 else { return nil }
            return min(1, fan.actualRPM / fan.maxRPM)
        }
        guard let fastest = fractions.max() else { return 0 }
        return 0.12 + fastest * 0.38
    }

    private func advance() {
        angle = (angle + turnsPerSecond / Self.framesPerSecond * 4).truncatingRemainder(dividingBy: 1)
        let next = Int(angle * Double(MenuBarFanIcon.rotorSteps)) % MenuBarFanIcon.rotorSteps
        if next != step { step = next }
    }
}
