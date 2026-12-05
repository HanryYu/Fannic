import Foundation
import CSMC
import FanlineHardware

/// The only write-capable object in Fanline. It is internal to the helper
/// executable; the menu-bar application links the read-only hardware module.
final class FanlineSMCController: @unchecked Sendable {
    private let handle: OpaquePointer

    init() throws {
        var openedHandle: OpaquePointer?
        let result = fanline_smc_open(&openedHandle)
        guard result == 0, let openedHandle else {
            throw FanlineIPCError.unsupportedHardware(Self.errorText(result))
        }
        handle = openedHandle
    }

    deinit {
        fanline_smc_close(handle)
    }

    func setAutomatic() throws {
        try check(fanline_smc_set_automatic(handle), operation: "return to automatic")
    }

    func setFirmwareHandoff(_ enabled: Bool) throws {
        try check(fanline_smc_set_firmware_handoff(handle, enabled ? 1 : 0),
                  operation: enabled ? "enable firmware handoff" : "release firmware handoff")
    }

    func setSpeed(fanID: Int, rpm: Double) throws {
        guard fanID >= 0, rpm.isFinite, rpm >= 0 else {
            throw FanlineIPCError.invalidRequest("fan speed must be finite and non-negative")
        }
        try check(fanline_smc_set_speed(handle, UInt32(fanID), rpm),
                  operation: "set fan \(fanID) speed")
    }

    private func check(_ result: Int32, operation: String) throws {
        guard result == 0 else {
            throw FanlineIPCError.hardwareFailure("\(operation): \(Self.errorText(result))")
        }
    }

    private static func errorText(_ result: Int32) -> String {
        String(cString: fanline_smc_error_string(result))
    }
}
