import Foundation
import IOKit
import IOKit.pwr_mgt
import FanlineHardware
import Darwin

@main struct FanlineHelperMain {
    static func main() {
        if CommandLine.arguments.contains("--diagnose") {
            do {
                let snapshot = try SMCReader().snapshot()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                FileHandle.standardOutput.write(try encoder.encode(snapshot))
                FileHandle.standardOutput.write(Data("\n".utf8))
            } catch {
                FileHandle.standardError.write(Data("Read-only diagnostic failed: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        guard geteuid() == 0 else {
            FileHandle.standardError.write(Data("FanlineHelper is managed by macOS. Use --diagnose for read-only diagnostics, or authorize the service in Fanline Settings.\n".utf8))
            exit(1)
        }
        let hardware = HelperHardware()
#if arch(arm64)
        let firmwareHandoff: (@Sendable (Bool) throws -> Void)? = { enabled in
            try hardware.firmwareHandoff(enabled)
        }
#else
        let firmwareHandoff: (@Sendable (Bool) throws -> Void)? = nil
#endif
        let operations = FanlineHelperOperations(
            snapshot: { try hardware.snapshot() },
            setAutomatic: { try hardware.automatic() },
            setSpeed: { try hardware.speed(fan: $0, rpm: $1) },
            setFirmwareHandoff: firmwareHandoff
        )
        let engine = FanlineHelperEngine(operations: operations)
        let power = HelperPowerObserver(engine: engine)
        guard power.start() else {
            engine.clientDisconnected()
            NSLog("Fanline helper cannot observe system sleep; refusing control")
            exit(1)
        }
        var signals: [DispatchSourceSignal] = []
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .utility))
            source.setEventHandler { engine.clientDisconnected(); exit(0) }
            source.resume()
            signals.append(source)
        }
        engine.startWatchdog()
        do {
            let server = try FanlineHelperServer(engine: engine)
            withExtendedLifetime((power, signals, engine)) { server.run() }
        } catch {
            engine.clientDisconnected()
            NSLog("Fanline helper refused to start: \(error.localizedDescription)")
            exit(1)
        }
    }
}

/// Connection creation is lazy so the daemon can still report an unavailable
/// controller instead of terminating in a launchd restart loop.
private final class HelperHardware: @unchecked Sendable {
    private let lock = NSLock()
    private var reader: SMCReader?
    private var writer: FanlineSMCController?

    func snapshot() throws -> HardwareSnapshot {
        lock.lock(); defer { lock.unlock() }
        if reader == nil { reader = try SMCReader() }
        guard let reader else { throw HardwareError.serviceUnavailable("reader initialization failed") }
        do {
            let value = try reader.snapshot()
            let ready = value.temperature != nil && !value.fans.isEmpty && value.fans.allSatisfy {
                $0.mode != "unknown" && $0.targetRPM != nil && $0.minRPM <= $0.maxRPM
            }
            return HardwareSnapshot(timestamp: value.timestamp, fans: value.fans, temperature: value.temperature,
                temperatureSource: value.temperatureSource, thermalState: value.thermalState,
                controlAvailability: ready ? "available" : "unsupported",
                controlReason: ready ? nil : "Required built-in temperature, fan mode, or target readback is unavailable on this machine.",
                mode: value.mode)
        } catch { self.reader = nil; throw error }
    }

    func automatic() throws {
        lock.lock(); defer { lock.unlock() }
        if writer == nil { writer = try FanlineSMCController() }
        try writer?.setAutomatic()
    }

    func speed(fan: Int, rpm: Double) throws {
        lock.lock(); defer { lock.unlock() }
        if writer == nil { writer = try FanlineSMCController() }
        try writer?.setSpeed(fanID: fan, rpm: rpm)
    }

    func firmwareHandoff(_ enabled: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        if writer == nil { writer = try FanlineSMCController() }
        try writer?.setFirmwareHandoff(enabled)
    }
}

private final class HelperPowerObserver {
    private let engine: FanlineHelperEngine
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var connection: io_connect_t = 0

    init(engine: FanlineHelperEngine) { self.engine = engine }

    func start() -> Bool {
        let context = Unmanaged.passUnretained(self).toOpaque()
        connection = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            guard let context else { return }
            let observer = Unmanaged<HelperPowerObserver>.fromOpaque(context).takeUnretainedValue()
            switch message {
            // IOMessage.h expands iokit_common_msg(code) to 0xe0000000 | code.
            // These function-like C macros are not imported by Swift.
            case 0xe0000270: // kIOMessageCanSystemSleep
                IOAllowPowerChange(observer.connection, Int(bitPattern: argument))
            case 0xe0000280: // kIOMessageSystemWillSleep
                observer.engine.clientDisconnected()
                IOAllowPowerChange(observer.connection, Int(bitPattern: argument))
            case 0xe0000300: // kIOMessageSystemHasPoweredOn
                // Do not reapply a previous curve or override after wake.
                observer.engine.clientDisconnected()
            default: break
            }
        }, &notifier)
        guard connection != 0, let port,
              let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else { return false }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        return true
    }

    deinit {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if connection != 0 { IOServiceClose(connection) }
        if let port { IONotificationPortDestroy(port) }
    }
}
