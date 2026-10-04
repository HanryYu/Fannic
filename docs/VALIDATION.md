> Current local delivery, 2026-10-04: the app and helper at `dist/Fanline.app` are ad-hoc signed, with no TeamIdentifier; the current keychain has zero valid code-signing identities. The registered helper is not running (launchctl: spawn failed, EX_CONFIG). Real fan control is **blocked**, regardless of historical control checks below. Direct profile selection, authorization continuation, cancellation and serialization now pass 9 simulated production-store checks, but no new physical fan-write validation has been performed. A properly signed app/helper and first-time macOS approval remain required.

## 2026-10-04 local signing and hardware follow-up

The current Mac17,2 host now has the user-authorized Apple Development signing identity migrated from ssh-mac. The matching Apple WWDR G3 intermediate was chain-validated and imported, with encrypted temporary transfer files removed on both machines. No local Xcode installation was required: this build used Command Line Tools and the installed macOS 26.5 SDK. Both application and helper use Team LVKMK8ZPGF; the installed bundle is `/Applications/Fanline.app`.

The current helper is running with the expected team/identifier launch constraint. The live XPC check returned the actual single-fan inventory. A bounded 20-second override requested 2617 RPM, confirmed manual mode and target readback, then observed 2696 RPM after the fan started. Explicit restoration confirmed System Automatic and a clean unmanaged marker. This is a short hardware check, not sustained-control or sleep/wake qualification. Evidence: `work/signing-migration/control-check-settled.log`.

Fixed a MainActor/XPC callback crash and supported controllers that explicitly lack Ftst. Only metadata `SmcNotFound (0x84)` permits a no-op handoff, and never after Ftst has been observed on the same handle. All other transport/readback failures remain errors. The protocol value is independently defined in [VirtualSMC's SMC header](https://github.com/acidanthera/VirtualSMC/blob/master/VirtualSMCSDK/AppleSmc.h). Pending automatic-recovery errors are now reported even when the prior mode was preparing.

Strict signatures, Swift 6 typechecking, simulated background callbacks, a production-engine recovery-error smoke, and the C bridge regression passed. The C test replaces IOKit calls and never touches hardware:

```sh
clang -std=c11 -Wall -Wextra -Werror -I Sources/CSMC/include \
  Tests/CSMCBridgeTests/FirmwareHandoffTests.c \
  -framework IOKit -framework CoreFoundation -lpthread \
  -o /tmp/fanline-firmware-handoff-tests
/tmp/fanline-firmware-handoff-tests
```

XCTest remains unavailable in the local CLT environment. Native Computer Use capture still fails with ScreenCaptureKit -3811; this follow-up does not claim visual or mouse-interaction acceptance. The earlier release-host observations below describe a different machine and date.


# Validation record

Date: 2026-09-17. Development release: 0.1.0.

## Host and scope

- Mac16,8, Apple M4 Pro, arm64.
- macOS 27.0 (26A428), Xcode 27.0, Swift 6.4.
- The product targets macOS 14+. Only this host was available for native compilation and read-only hardware validation. Minimum-OS and Intel execution are not verified.
- Automated development tests and diagnostics did not register a daemon or request fan writes. After the installed app was launched, service authorization and a real temporary override were observed through read-only checks; those later observations are distinguished below.

## Test method

`swift test --disable-sandbox --cache-path "$PWD/.build/cache"` builds and executes the Foundation, app-store, and injected helper tests. All hardware-control tests use fake operations and clocks. Application tests use temporary profile directories, isolated preferences, and disabled monitoring.

Final result: **49 tests passed, 0 failures** — 20 core, 14 app, and 15 helper tests. The final Release build succeeded. SwiftPM only reported that user-level cache directories were unavailable inside the development sandbox; the build used its project-local cache instead.

Native view rendering uses `NSHostingView` and `NSBitmapImageRep`. It exercises the shipped SwiftUI views at the default and minimum window sizes with explicitly injected telemetry. These PNGs are layout evidence, not screenshots of live hardware or proof of native mouse/keyboard interaction.

## Read-only hardware evidence

The helper's dedicated `--diagnose` branch only constructs `SMCReader`; it does not construct a writer, register a daemon, or call control operations. The development sandbox denied AppleSMC access, so this diagnostic was run outside that sandbox as the ordinary logged-in user.

A successful snapshot from the signed Release diagnostic at 08:53:08 UTC reported (raw evidence: [hardware-readonly.json](hardware-readonly.json)):

| Reading | Value |
| --- | --- |
| Built-in SoC die aggregate | 61.796 °C |
| Fan 1 actual / target | 2313.25 / 2317 RPM |
| Fan 2 actual / target | 2512.32 / 2502 RPM |
| Both fans' minimum / maximum | 2317 / 7826 RPM |
| Fan mode | Automatic |
| Thermal state | Nominal |

Actual tachometer speed can sit slightly below a minimum target while the firmware settles. The diagnostic does not equate target RPM with actual RPM. The aggregate is Fanline's identified built-in die sensor source; it is not evidence of Apple's private factory-policy input.

## Packaged application and runtime

- Installed and launched at `/Applications/Fanline.app`; process launch confirmed from that exact executable path.
- App and helper carry the same Apple Development Team ID. `codesign --verify --deep --strict` passed for the packaged and installed app.
- Host-architecture release: arm64. The application bundle is approximately **3.1 MiB**, including the embedded helper and daemon plist. The distributable ZIP is approximately **772 KiB**.
- A five-second `sample` capture at 17:02:47 +0800 reported **physical footprint 62.4M**, peak **81.9M**. See [runtime-evidence.txt](runtime-evidence.txt). RSS was higher because it is a different measurement and includes resident mappings.
- Uncontrolled foreground CPU snapshots ranged from 0.0% to 24.0%. The stack capture includes native status-menu expansion/tracking, so these are **not idle CPU benchmarks**. Most sampled thread tops were kernel waits; this short inspection found no evidence of a persistent busy loop. It does not certify active-control energy use or sustained performance.
- Installing and launching the app did not automatically register its service. A subsequent read-only `launchctl print system/io.fanline.helper` check confirmed the optional service had been authorized and was running under ServiceManagement, with the expected bundle identifier and signing team.

## Observed on-device control

After the app was installed, normal application use enabled a timed override. The agent did not issue an apply/override command or change the selected mode. At 09:06:24 UTC, a read-only diagnostic observed both fans in manual mode with **5000 RPM targets** and **4991.68 / 5006.88 RPM actual speeds**, at 53.40°C. The helper's durable marker independently reported `managed=true`, `mode=override`, with an expiration of 09:07:59.409825 UTC.

Evidence: [hardware-after-launch.json](hardware-after-launch.json), [observed-control-state.json](observed-control-state.json). This confirms one real 5000-RPM override on this M4 Pro/macOS 27 host. The diagnostic's `controlAvailability=readOnly` describes the diagnostic reader's permissions; it does not mean the separately running helper is read-only.

After the recorded deadline, the marker reported `mode=automatic`, `managed=false`, `dirty=false`. A 09:09:03 UTC diagnostic independently confirmed both fan modes were automatic, targets had returned to **2317 / 2502 RPM**, and actual readings were **2329.66 / 2522.39 RPM**. The agent issued no cancellation or restore command during this observation. Evidence: [hardware-after-expiry.json](hardware-after-expiry.json), [control-state-after-expiry.json](control-state-after-expiry.json).

This is an observed authorization → temporary speed → post-expiry automatic-recovery path during normal application use, not an isolated laboratory run. A final resource snapshot recorded helper RSS of 10,800 KiB; the app footprint measurement above excludes the separate helper.

## Acceptance boundaries

- Service registration, one physical temporary-speed operation, and automatic recovery after its deadline have on-device evidence. Sleep, crash/disconnect recovery, relaunch with a dirty marker, continuous thermal-ramp behavior, and prolonged control still need controlled on-device testing; their current automated coverage uses injected hardware.
- Apple Silicon handoff and Intel control remain experimental in this release. Private interfaces can change with macOS or hardware.
- Native computer-use capture failed with ScreenCaptureKit error `-3811`. As a result, title-bar/settings-tab chrome, menu tracking, native drag/keyboard events, System Settings authorization, and login launch have not been visually exercised end to end. View content is covered by the rendered evidence and state tests.
- Development code signing is not notarization. No public GitHub release, remote push, or notarization was performed.
- A short idle process sample is not a benchmark for active privileged control, sustained load, or energy use. Measure those separately before making performance guarantees.

See the root [design QA report](../design-qa.md) for the selected concept comparison and view-layout iterations.
