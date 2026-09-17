# Fanline

A native macOS fan utility built around **temperature curves**, with precise point editing and short-lived menu-bar overrides.

SwiftUI · Swift 6 · IOKit · signed XPC helper · no third-party packages

![Fanline curve editor with an injected read-only test fixture](docs/images/main.png)

The image is rendered from the native views with test telemetry. Live readings come from hardware; missing values are never replaced with this fixture.

## Features

- A horizontal library of curve profiles, with create, duplicate, rename, delete, and JSON import/export.
- Temperature/RPM editing by dragging, arrow keys, or precise numeric inputs. Piecewise-linear interpolation and monotonic validation keep curves predictable.
- System Automatic, a running curve, or a temporary fixed speed. The menu bar asks for speed first, then 5/15/30/60 minutes or **Until stopped**.
- Native Settings from the toolbar, menu bar, and **⌘,**: login launch, menu-bar content, Celsius/Fahrenheit, refresh interval, preferred override duration, and control-service authorization.
- Local JSON storage, atomic writes, explicit import validation, and recovery copies for damaged files.
- No accounts, analytics, networking, web runtime, or background chart animation.

## Temperature and hardware support

**System Automatic delegates to Apple.** Apple does not expose the exact temperature inputs or algorithm of its factory fan policy. Custom curves use observed built-in CPU/GPU thermal readings, with their provenance shown in the app. They do not claim to reproduce Apple's policy and do not offer disk/SSD/ambient sensor pickers.

Fan reads and writes use an undocumented AppleSMC interface. Temperature reads on Apple Silicon also use exported IOKit HID functions. Compatibility can change with the machine and OS. The app reports unavailable sources and refused writes; it never substitutes example values for missing telemetry.

The UI remains a curve editor and read-only monitor until its service is authorized in Settings. The service validates the client's signing identity and accepts only a small Codable command protocol. Fan targets are clamped to hardware limits. Firmware refusal is an error, not a successful transition. Apple Silicon uses a bounded, cancellable control handoff; the app shows **Preparing control** until mode and target readback confirm it. Temporary durations begin only after confirmation.

See [the hardware notes](docs/hardware.md) and [the product contract](docs/PRODUCT.md) for exact implementation boundaries. Current validation and known limitations are recorded in [VALIDATION.md](docs/VALIDATION.md).

## Build and run

Requires macOS 14+, Xcode with Swift 6, and an Apple development or distribution signing identity for privileged control. Open `Package.swift` in Xcode, or run:

```sh
./script/build_and_run.sh --verify
```

The script builds a release configuration, stages `dist/Fanline.app`, signs the helper and app, and launches the bundle. It does **not** install or authorize a daemon automatically. The project's Codex Run action calls the same script.

Set your own identity when building from source:

```sh
FANLINE_SIGN_IDENTITY="Apple Development: Your Name (IDENTITY)" ./script/build_and_run.sh
```

For local read-only development without a signing certificate:

```sh
FANLINE_SIGN_IDENTITY=- ./script/build_and_run.sh --preview
```

`--preview` builds only the UI into `work/preview/Fanline.app`. It does not bundle the privileged service. `--build` packages without launching; `--logs`, `--telemetry`, and `--debug` provide development diagnostics. `FANLINE_CONFIGURATION=debug` selects a debug build.

The local build script uses project-local caches and disables SwiftPM's nested build sandbox because the development host may already run inside a filesystem sandbox. There are no package plugins or remote dependencies.

## Enable control

1. Keep the signed application at a stable path (normally `/Applications/Fanline.app`).
2. Open **Settings → Control → Authorize fan control**.
3. Approve the service in macOS System Settings if requested.
4. Return to Fanline, refresh service status, and apply a curve or choose a menu-bar override.

Signing and local launch are not notarization. Public distribution needs your own Developer ID certificate, notarization, and testing on each claimed hardware/OS combination.

## Recovery behavior

The helper owns the control lease and override deadline. It restores automatic mode on expiration, client loss, invalid temperature, unsafe thermal state, sleep, and failed control operations. “Until stopped” is still bounded by the client's heartbeat health. Relaunch and wake do not silently reapply a custom profile.

Recovery writes are verified and can themselves fail if hardware stops responding. The app must surface that failure; no third-party application can guarantee recovery from an unresponsive controller or kernel. Do not run multiple fan-writing utilities simultaneously.

## Tests

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" \
  swift test --disable-sandbox --cache-path "$PWD/.build/cache"
```

Core tests cover validation, interpolation, clamping, thermal safeguards, timing, sleep/wake, and document decoding. Application tests use isolated storage. Helper tests inject hardware and clocks; tests never change real fan speeds.

## Structure

| Module | Responsibility |
| --- | --- |
| `FanlineCore` | Validated curves, control policy, timing, profile documents |
| `FanlineHardware` | Read-only Swift hardware facade and shared XPC messages |
| `CSMC` | Small C bridge for the private SMC/HID transport |
| `FanlineHelper` | Authenticated daemon, privileged control and recovery |
| `Fanline` | Native windows, curve editor, settings, menu bar, persistence |

Profiles live in `~/Library/Application Support/Fanline/profiles.json`. The helper's recovery marker belongs to `/Library/Application Support/Fanline/` and is not used by the app's read-only mode.

## Contributing

Keep hardware operations out of views. Validate inputs at both the UI and privilege boundary. Every change to recovery behavior needs a deterministic test. Hardware reports should include model, OS version, capability/error output, and whether control was actually tested. Never claim a sensor is Apple's factory-policy input without evidence.

MIT License, including the original curve artwork used for the application icon. Interface controls use system-provided SF Symbols at runtime. Apple, macOS, and SF Symbols are trademarks of Apple Inc.; this is an independent project.
