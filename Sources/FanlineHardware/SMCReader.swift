import Foundation
import CSMC

/// A serialized, read-only AppleSMC reader.
///
/// The reader intentionally has no fan-control methods. A caller can observe
/// actual tachometer values and controller limits without obtaining a
/// write-capable interface. The privileged helper owns any control handle
/// separately.
public final class SMCReader: @unchecked Sendable {
    private let handle: OpaquePointer
    private let queue = DispatchQueue(label: "io.fanline.hardware.smc-reader",
                                      qos: .userInitiated)

    public init() throws {
        var openedHandle: OpaquePointer?
        let result = fanline_smc_open(&openedHandle)
        guard result == 0, let openedHandle else {
            throw Self.makeError(code: result, operation: "open")
        }
        handle = openedHandle
    }

    deinit {
        fanline_smc_close(handle)
    }

    /// Takes one coherent hardware snapshot. Calls are serialized even if
    /// multiple UI or helper queues request readings concurrently.
    public func snapshot() throws -> HardwareSnapshot {
        try queue.sync {
            try readSnapshot()
        }
    }

    private func readSnapshot() throws -> HardwareSnapshot {
        var raw = FanlineSMCSnapshot()
        let result = fanline_smc_snapshot(handle, &raw)
        guard result == 0 else {
            throw Self.makeError(code: result, operation: "read")
        }

        let fanCount = Int(raw.fan_count)
        guard fanCount > 0, fanCount <= 16 else {
            throw HardwareError.unsupportedHardware("no readable fan entries")
        }

        var fans: [FanReading] = []
        fans.reserveCapacity(fanCount)
        for index in 0..<fanCount {
            var rawFan = FanlineSMCFan()
            let fanResult = fanline_smc_snapshot_get_fan(&raw,
                                                         UInt32(index),
                                                         &rawFan)
            guard fanResult == 0 else {
                throw Self.makeError(code: fanResult, operation: "read fan")
            }
            guard rawFan.actual_rpm.isFinite,
                  rawFan.min_rpm.isFinite,
                  rawFan.max_rpm.isFinite,
                  rawFan.actual_rpm >= 0,
                  rawFan.min_rpm >= 0,
                  rawFan.max_rpm > 0,
                  rawFan.min_rpm <= rawFan.max_rpm else {
                throw HardwareError.invalidReading("fan \(rawFan.id) reported invalid limits")
            }
            fans.append(FanReading(id: Int(rawFan.id),
                                   name: "Fan \(rawFan.id + 1)",
                                   actualRPM: rawFan.actual_rpm,
                                   minRPM: rawFan.min_rpm,
                                   maxRPM: rawFan.max_rpm,
                                   mode: Self.modeString(rawFan.mode, isValid: rawFan.mode_valid != 0),
                                   targetRPM: rawFan.target_valid != 0 ? rawFan.target_rpm : nil))
        }

        let hasTemperature = raw.has_temperature != 0 && raw.temperature.isFinite
        let temperature = hasTemperature ? raw.temperature : nil
        let source: String
        if raw.has_soc_die_temperature != 0 {
            // M-series machines commonly expose no named GPU sensor. This is
            // the hottest value among the valid PMU die sensors, and is
            // deliberately labelled as Fanline's aggregate rather than as
            // Apple's private fan-policy input.
            source = "built-in SoC die aggregate (maximum valid die reading)"
        } else {
            switch (raw.has_cpu_temperature != 0, raw.has_gpu_temperature != 0) {
        case (true, true):
            source = "built-in CPU/GPU thermal aggregate (maximum valid source)"
        case (true, false):
            source = "built-in CPU thermal source"
        case (false, true):
            source = "built-in GPU thermal source"
        default:
            source = "unavailable: built-in CPU/GPU thermal source not exposed"
            }
        }

        let mode = Self.modeString(raw.mode, isValid: raw.mode_valid != 0)
        let reason = "Fannic hardware access is read-only; control requires the authorized helper."
        return HardwareSnapshot(timestamp: Date(),
                                fans: fans,
                                temperature: temperature,
                                temperatureSource: source,
                                thermalState: Self.thermalStateString,
                                controlAvailability: "readOnly",
                                controlReason: reason,
                                mode: mode)
    }

    private static func makeError(code: Int32, operation: String) -> HardwareError {
        if code == -2 || code == -3 {
            let reason = String(cString: fanline_smc_error_string(code))
            return .serviceUnavailable(reason)
        }
        if code == -6 {
            let reason = String(cString: fanline_smc_error_string(code))
            return .unsupportedHardware(reason)
        }
        return .transportFailure(code: code, operation: operation)
    }

    private static func modeString(_ mode: UInt8, isValid: Bool) -> String {
        guard isValid else { return "unknown" }
        switch mode {
        case 0:
            return "automatic"
        case 1:
            return "manual"
        case 3:
            return "system"
        default:
            return "unknown"
        }
    }

    private static var thermalStateString: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            return "nominal"
        case .fair:
            return "fair"
        case .serious:
            return "serious"
        case .critical:
            return "critical"
        @unknown default:
            return "unknown"
        }
    }
}
