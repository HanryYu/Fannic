# Hardware & Helper Architecture

This document describes Fannic's hardware interface, temperature provenance boundaries, and fail-safe state machine.

## Temperature Provenance

Apple's public `ProcessInfo.thermalState` API reports coarse system states (`nominal`, `fair`, `serious`, `critical`) rather than raw fan-policy inputs or factory thresholds. Accordingly, Fannic never presents its readings as Apple's factory fan input.

- **Apple Silicon:** Enumerates built-in IOKit HID thermal sensors matching known internal SoC die names (`pACC MTR Temp Sensor`, `eACC MTR Temp Sensor`, `GPU MTR Temp Sensor`, `PMU tdie*`, `PMU2 tdie*`), filters for finite values in `(0, 130] °C`, and reports the maximum valid die reading (`built-in SoC die aggregate`). Battery, NAND, calibration, and proximity sensors are excluded.
- **Intel:** Reads bounded built-in AppleSMC CPU/GPU sensor keys and selects the maximum valid reading.
- **Read-only diagnostics:** Run `FanlineHelper --diagnose` to inspect the `HardwareSnapshot` produced by `SMCReader` without performing any hardware writes or registering a LaunchDaemon.

If built-in temperature readings become unavailable, stale (> 5 seconds), reach 100 °C, or `thermalState` enters `serious`/`critical`, the helper stops custom control and restores System Automatic mode.

## AppleSMC Reads, Writes & Firmware Handoff

`CSMC` performs serialized AppleSMC user-client calls and checks IOKit status codes, SMC result bytes, and exact output sizes on every request. Snapshots require every fan reported by `FNum` (1–16 fans) to provide valid current, minimum, and maximum RPM values; partial fan lists are rejected.

Hardware writes exist only inside `FanlineHelper`'s `FanlineSMCController`:

- Every target RPM is clamped to the fan's hardware-reported `[minRPM, maxRPM]` range.
- After writing mode and target RPM, the helper reads back every fan to confirm manual mode and target acceptance. Partial failures trigger a full rollback to System Automatic.
- On newer Apple Silicon systems where direct `F0Md`/`F0Tg` writes are initially gated by the thermal manager, the arm64 helper performs a bounded, cancellable firmware handoff (`Ftst=1`) with a 9-second monotonic deadline:
  1. Validate temperature, fan inventory, and curve/target inputs, then persist a root-owned dirty marker.
  2. Immediately return `mode=preparing` over XPC so client calls never stall.
  3. Advance once per second with fresh temperature readings, writing and verifying all fans together before transitioning to `profile` or `override`.
  4. Start timed override countdowns only after all fans confirm manual control.
  5. Cancellation, automatic mode, disconnect, sleep, or timeout stop custom writes and restore automatic mode plus `Ftst=0`.

Because AppleSMC keys, HID sensor names, and `Ftst` semantics are undocumented interfaces, behavior can vary across Mac models and macOS releases. Fannic treats firmware refusal as an explicit error rather than masking it as success.

## Helper Fail-Safe Recovery & IPC Security

`FanlineHelperEngine` runs as a serial state machine with injectable hardware operations (`FanlineHelperOperations`) for deterministic unit testing:

- **Dirty state marker:** Persisted before any write at `/Library/Application Support/Fanline/managed-state.json`. Symlinks and group/world-writable paths are rejected; if the marker cannot be written safely, control is refused.
- **Heartbeat lease:** Active custom control requires explicit `.heartbeat` renewals within a 12-second window. Status polls and curve evaluations do not extend the lease.
- **Verified restoration:** Restoring System Automatic resets every fan, clears `Ftst=0`, and verifies readback across all fans. If verification fails, the helper stays in `recovering` mode and retries on subsequent ticks while rejecting new custom control requests. On helper startup, any leftover dirty marker triggers the same recovery path.
- **Signed XPC boundary:** `FanServiceProtocol` exposes a single `request(_:reply:)` method with a 1 MiB message limit. The XPC listener enforces a code-signing requirement derived from the helper's own signing team and the fixed client identifier `io.fanline.app`. Registration is handled by macOS `SMAppService` only when initiated by the user in Settings.
