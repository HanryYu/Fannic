import Foundation
import FanlineHardware

/// SMC calls are synchronous and serialized off the main actor.
actor HardwareMonitor {
    private var reader: SMCReader?
    func snapshot() throws -> HardwareSnapshot {
        do {
            if reader == nil { reader = try SMCReader() }
            guard let reader else { throw LibraryError.message("Hardware reader is unavailable.") }
            return try reader.snapshot()
        } catch { reader = nil; throw error }
    }
}
