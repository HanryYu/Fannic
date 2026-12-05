import Foundation
import FanlineCore
import FanlineHardware

protocol HardwareMonitoring: Sendable {
    func snapshot() async throws -> HardwareSnapshot
}

/// SMC calls are synchronous and serialized off the main actor.
actor HardwareMonitor: HardwareMonitoring {
    private var reader: SMCReader?
    func snapshot() throws -> HardwareSnapshot {
        do {
            if reader == nil { reader = try SMCReader() }
            guard let reader else { throw LibraryError.message(L10n.tr("Hardware reader is unavailable.")) }
            return try reader.snapshot()
        } catch { reader = nil; throw error }
    }
}
