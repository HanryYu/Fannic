# Fannic

A native macOS fan utility built around **temperature curves**, with precise point editing and short-lived menu-bar overrides.

SwiftUI · Swift 6 · IOKit · signed XPC helper · no third-party packages

![Fannic curve editor with an injected read-only test fixture](docs/images/main.png)

The image is rendered from the native views with test telemetry. Live readings come from hardware; missing values are never replaced with this fixture.

## Features

- A scrollable sidebar of curve profiles, with create, duplicate, rename, delete, and JSON import/export. Clicking a profile (or choosing it from the menu) requests activation immediately. First-time macOS approval continues the original selection automatically; no second Apply or Set up action is needed. Editing an active curve keeps an explicit Apply changes action.
- Temperature/RPM editing by dragging, arrow keys, or precise numeric inputs. Piecewise-linear interpolation and monotonic validation keep curves predictable.
- System Automatic, a running curve, or a temporary fixed speed. **Fixed RPM…** opens an editor for speed and duration with shared hardware-range validation. The menu bar asks for speed first, then 5/15/30/60 minutes or **Until stopped**.
- A resizable curve editor, starting at 960 × 640, with a visible **Settings** button, also accessible from the menu bar and **⌘,**: login launch, app visibility, menu-bar content, Celsius/Fahrenheit, refresh interval, preferred override duration, and control-service authorization.
- English and Simplified Chinese, with a Follow System default and an instant language selector in Settings → General. Profile names and exported data remain unchanged.
- A compact 570 × 540 Settings window contains General, Display, Control, and About panels. Display settings include a live menu-bar preview. The editor has mutually exclusive Curve and Table modes. Drag points or double-click to add them in Curve; edit temperature/RPM rows, add a row, or remove a row in Table. Invalid table input stays inline and blocks navigation until corrected or cancelled. Both modes share the same profile and retain the persistent control action area and light/dark appearance. Sensor details and hardware limits are available from the chart’s information button.
- Choose menu bar and Dock, menu bar only, or hide both in **Settings → Display**. Visibility changes take effect immediately and are saved. When both are hidden, reopen Fannic from Finder or Spotlight to return to the editor and Settings; closing the window keeps the app running.
- Local JSON storage, atomic writes, explicit import validation, and recovery copies for damaged files.
- No accounts, analytics, networking, web runtime, or background chart animation.

## Temperature and hardware support

**System Automatic delegates to Apple.** Apple does not expose the exact temperature inputs or algorithm of its factory fan policy. Custom curves use observed built-in CPU/GPU thermal readings, with their provenance shown in the app. They do not claim to reproduce Apple's policy and do not offer disk/SSD/ambient sensor pickers.

Fan reads and writes use an undocumented AppleSMC interface. Temperature reads on Apple Silicon also use exported IOKit HID functions. Compatibility can change with the machine and OS. The app reports unavailable sources and refused writes; it never substitutes example values for missing telemetry.

Read-only monitoring starts when the app launches, without opening Settings, authorizing the control service, or clicking refresh. Sampling retries automatically and resumes after wake, independently of control operations and connection failures. A stopped fan reporting 0 RPM is a valid reading.

The UI remains a curve editor and read-only monitor until its service is authorized in Settings. The service validates the client's signing identity and accepts only a small Codable command protocol. Fan targets are clamped to hardware limits. Firmware refusal is an error, not a successful transition. Apple Silicon uses a bounded, cancellable control handoff; the app shows **Preparing control** until mode and target readback confirm it. Temporary durations begin only after confirmation.

See [the hardware notes](docs/hardware.md) and [the product contract](docs/PRODUCT.md) for exact implementation boundaries. Current validation and known limitations are recorded in [VALIDATION.md](docs/VALIDATION.md).

## Build and run

Requires macOS 14+, a Swift 6 toolchain (Command Line Tools or Xcode), and an Apple development or distribution signing identity for privileged control. An existing identity can be imported without installing Xcode. Open `Package.swift` in Xcode if available, or run:

```sh
./script/build_and_run.sh --verify
```

The script builds a release configuration, stages `dist/Fannic.app`, signs the helper and app, and launches the bundle. It does **not** install or authorize a daemon automatically. The project's Codex Run action calls the same script.

Set your own identity when building from source:

```sh
FANLINE_SIGN_IDENTITY="Apple Development: Your Name (IDENTITY)" ./script/build_and_run.sh
```

For local read-only development without a signing certificate:

```sh
FANLINE_SIGN_IDENTITY=- ./script/build_and_run.sh --preview
```

`--preview` builds only the UI into `work/preview/Fannic.app`. It does not bundle the privileged service. `--build` packages without launching; `--logs`, `--telemetry`, and `--debug` provide development diagnostics. `FANLINE_CONFIGURATION=debug` selects a debug build. `FANLINE_SDK=/path/to/MacOSX.sdk` selects an installed SDK when the default toolchain SDK is incompatible.

The local build script uses project-local caches and disables SwiftPM's nested build sandbox because the development host may already run inside a filesystem sandbox. There are no package plugins or remote dependencies.

## Enable control

1. Keep the signed application at a stable path (normally `/Applications/Fannic.app`).
2. Select a curve profile. Fannic registers the service when necessary.
3. Approve the service in macOS System Settings if requested.
4. Fannic detects approval and activates the selected profile automatically. Cancel clears the pending selection. Pending activation is not persisted and is cancelled on sleep or quit. Settings → Control remains available for service management.

An ad-hoc or incomplete build shows its control limitation immediately instead of presenting a setup flow that cannot succeed. It still provides read-only monitoring. There must be an actual signing identity before a signed control build can be produced.

Signing and local launch are not notarization. Public distribution needs your own Developer ID certificate, notarization, and testing on each claimed hardware/OS combination.

## Recovery behavior

The helper owns the control lease and override deadline. It restores automatic mode on expiration, client loss, invalid temperature, unsafe thermal state, sleep, and failed control operations. “Until stopped” is still bounded by the client's heartbeat health. The helper never reapplies a profile on its own after relaunch or wake; the app asks again for the curve the user last chose once control is safe, unless that is turned off in Settings.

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

MIT License. The application icon uses an editable layered SVG exhaust fan with four broad ice-white blades over a blue engineering grid, with a matching original menu-bar glyph. Interface controls use system-provided SF Symbols at runtime. Apple, macOS, and SF Symbols are trademarks of Apple Inc.; this is an independent project.

## Localization

Language selection is stored in the existing preferences document; missing or unknown language values fall back to Follow System. Unsupported system languages fall back to English. App-owned text updates immediately; macOS-provided panels and system error details may follow the system language. Existing profile names, hardware identifiers, JSON keys, and helper protocol values are not translated.

English source keys and Simplified Chinese translations live in `Sources/FanlineCore/Resources/{en,zh-Hans}.lproj/Localizable.strings`. Use `L10n.tr` with stable keys and format placeholders; pass profile names as values. To add a language, add its resource folder and `AppLanguage` case, update the supported locale lists in `Localization.swift` and `Resources/Info.plist`, then run `python3 script/check_localization.py`. The build script includes the resource bundle inside the signed app.
