<div align="center">
  <img src="Resources/Branding/AppIcon-Default.png" width="96" height="96" alt="Fannic App Icon" />
  <h1>Fannic</h1>
  <p><strong>Native macOS fan control built around custom temperature curves, menu bar overrides, and fail-safe recovery.</strong></p>

  <p>
    <a href="https://github.com/HanryYu/Fannic/actions/workflows/ci.yml">
      <img src="https://github.com/HanryYu/Fannic/actions/workflows/ci.yml/badge.svg" alt="CI Status" />
    </a>
    <a href="https://github.com/HanryYu/Fannic/releases">
      <img src="https://img.shields.io/github/v/release/HanryYu/Fannic?label=Release" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-0071e3" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-6-f05138" alt="Swift 6" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL v3" />
    </a>
  </p>

  <p>
    <a href="#thermal-aware-menu-bar">Menu Bar</a> ·
    <a href="#features">Features</a> ·
    <a href="#installation">Installation</a> ·
    <a href="#architecture--safety-model">Safety Model</a> ·
    <a href="#building-from-source">Build from Source</a> ·
    <a href="#faq">FAQ</a>
  </p>
</div>

<p align="center">
  <img src="docs/images/hero-desktop.png" alt="Fannic curve editor and menu bar panel on macOS" width="100%" />
</p>

---

## Overview

**Fannic** is a lightweight, zero-dependency macOS utility written in Swift 6, SwiftUI, and IOKit. It lets you monitor built-in Mac temperatures and fan speeds, define piecewise-linear temperature-to-RPM fan curves, and trigger timed fixed-speed overrides from the menu bar—while keeping privileged hardware writes isolated inside a signed root XPC LaunchDaemon that automatically hands control back to macOS if anything goes wrong.

- **Native & Lightweight** — Built purely with SwiftUI, AppKit, Foundation, and IOKit. No Electron, no web views, and zero third-party Swift packages.
- **Transparent & Honest** — Clearly shows temperature provenance and hardware limits; never fakes Apple's factory curve or substitutes synthetic readings when sensors are unavailable.
- **Bilingual (English & 简体中文)** — Follows macOS system language by default, with instant in-app switching in Settings.
- **Private by Design** — No accounts, no analytics, and no telemetry. Network access is used solely for optional GitHub Releases update checks (which can be disabled in Settings).

---

## Thermal-Aware Menu Bar

The menu bar panel adapts its atmosphere to live Mac temperatures—cool sky blue at idle, dusk violet under moderate load, and warm sunset ember under heavy thermal load—and supports Icon, Temperature, and Fan Speed readouts.

<p align="center">
  <img src="docs/images/menubar-temperatures.png" alt="Fannic menu bar panel across cool, warm, and high-load temperatures" width="100%" />
</p>

---

## Features

- **Temperature Curve Profiles** — Create, duplicate, rename, delete, and import/export validated JSON profile libraries. Editing a curve keeps drafts isolated from the active profile until you explicitly apply changes.
- **Curve & Table Editors** — Drag points directly on the curve, double-click to add points, nudge with arrow keys, or switch to the inline numeric table mode. Monotonic validation and hardware-range clamping keep curves predictable.
- **Menu Bar Quick Controls** — Switch between **System Automatic**, any saved curve profile, or a temporary fixed RPM override (5, 15, 30, 60 minutes, or until stopped) in one click.
- **Fail-Safe Privileged Helper** — All AppleSMC writes run inside a signed `SMAppService` LaunchDaemon with code-signing verification, a 12-second heartbeat lease, and automatic restoration to System Automatic on app exit, disconnect, sleep, stale readings, or critical thermal pressure.
- **Flexible Visibility & Launch at Login** — Run in Menu Bar + Dock, Menu Bar only, or hidden (reopen from Finder or Spotlight). Launch at login is enabled automatically on first run from `/Applications` and can be toggled anytime in Settings.
- **Built-In Software Updates** — Optional automatic and manual update checks via GitHub Releases, with in-app release notes, `codesign` & Developer Team ID verification, and one-click DMG download and installation.
- **English & Simplified Chinese** — Full localization across the editor, menu bar, settings, and alerts.

---

## System Requirements & Compatibility

| Requirement | Details |
| :--- | :--- |
| **Operating System** | macOS 14.0 (Sonoma) or later |
| **Hardware** | Apple Silicon (M-series) and Intel Macs with controllable built-in fans |
| **Read-Only Monitoring** | Works immediately on launch without extra authorization |
| **Active Fan Control** | Requires a developer-signed build and user-approved `SMAppService` helper in **Settings → Control** |

> **Hardware Note:** Fan control relies on undocumented AppleSMC keys (and on newer Apple Silicon Macs, a bounded, cancellable `Ftst` firmware handoff). Behavior can vary across Mac models and macOS releases. When firmware refuses a write, Fannic reports an explicit error and restores System Automatic rather than masking the failure. See [docs/hardware.md](docs/hardware.md) for full details.

---

## Installation

### Option 1: Homebrew (Recommended)

```sh
brew install --cask HanryYu/tap/fannic
```

To upgrade later:

```sh
brew upgrade --cask HanryYu/tap/fannic
```

### Option 2: Download Release DMG

1. Download the latest `Fannic-<version>-arm64.dmg` from [GitHub Releases](https://github.com/HanryYu/Fannic/releases).
2. Open the DMG and drag **Fannic.app** into **Applications**.
3. Launch **Fannic** from Applications.
   - Read-only fan and temperature monitoring starts immediately.
   - To enable custom curves and fixed-RPM overrides, open **Settings → Control** (`⌘,`) and authorize the background helper service.

> **Code Signing & Notarization:** Release builds are signed with an Apple Developer ID (`--options runtime --timestamp`), notarized by Apple, and stapled for Gatekeeper. You can verify any downloaded image or bundle before running it:
> ```sh
> spctl --assess --type execute --verbose=2 /Applications/Fannic.app
> codesign --verify --deep --strict --verbose=2 /Applications/Fannic.app
> ```

### Option 3: Build from Source

See [Building from Source](#building-from-source) below.

---

## Usage & Keyboard Shortcuts

| Action | Shortcut |
| :--- | :--- |
| Open Settings | `⌘ ,` |
| New Profile | `⌘ N` |
| Duplicate Profile | `⇧ ⌘ D` |
| Import Profiles | `⌘ O` |
| Export Profiles | `⇧ ⌘ E` |
| Activate Selected Profile | `⌘ ↩` |
| Return to System Automatic | `⇧ ⌘ A` |
| Add Curve Point | Double-click on the curve chart |
| Nudge Selected Point | Arrow keys (`Shift` / `Option` for step sizes) |

---

## Architecture & Safety Model

Fannic strictly separates UI, core math, hardware reads, and privileged writes:

```text
Sources/
├── Fanline/           SwiftUI UI, menu bar panel, settings, updater, XPC client
├── FanlineCore/       Pure Foundation curve interpolation, validation, persistence, SemVer, l10n
├── FanlineHardware/   Read-only IOKit/AppleSMC snapshot reader and Codable XPC protocol
├── FanlineHelper/     Privileged SMAppService LaunchDaemon, lease watchdog, SMC controller
└── CSMC/              Minimal C bridge for serialized AppleSMC user-client access
```

### Key Safeguards

1. **Isolated Root Helper:** The main GUI process never writes to AppleSMC directly.
2. **Code-Signing Enforcement:** The helper's XPC listener verifies both the fixed app bundle identifier (`io.fanline.app`) and matching Developer Team Identifier before accepting any command.
3. **Dirty-State Recovery Marker:** Before any write, the helper records a root-owned state marker (rejecting symlinks and group/world-writable directories). If the Mac or helper restarts unexpectedly, leftover state triggers automatic restoration to System Automatic.
4. **6-Second Heartbeat Lease:** Active custom control requires explicit heartbeat renewals from the app. App exit, crash, XPC disconnect, system sleep, missing/stale sensors (> 5s), temperatures ≥ 100 °C, or `serious`/`critical` macOS thermal pressure all restore System Automatic.
5. **Verified Updates:** The in-app updater accepts HTTPS URLs exclusively from GitHub domains, verifies `codesign --verify --deep --strict`, and rejects any update whose signing Team Identifier does not match the currently installed app.

Read more in [SECURITY.md](SECURITY.md), [docs/PRODUCT.md](docs/PRODUCT.md), and [docs/hardware.md](docs/hardware.md).

---

## Localization

Fannic ships with full **English** and **Simplified Chinese (`zh-Hans`)** localizations:

- `Sources/FanlineCore/Resources/en.lproj/Localizable.strings`
- `Sources/FanlineCore/Resources/zh-Hans.lproj/Localizable.strings`

To contribute another language:
1. Add `<locale>.lproj/Localizable.strings` under `Sources/FanlineCore/Resources/`.
2. Register the locale in `Sources/FanlineCore/Localization.swift` and `Resources/Info.plist`.
3. Verify complete key and placeholder parity with:
   ```sh
   python3 script/check_localization.py
   ```

---

## Building from Source

### Prerequisites

- macOS 14.0+
- Swift 6 toolchain (Xcode or Command Line Tools)
- An Apple signing identity (`Apple Development` for local use, `Developer ID Application` for public distribution) to use the privileged helper. Ad-hoc signing (`FANLINE_SIGN_IDENTITY=-`) works for UI development and read-only monitoring.

### Development Commands

```sh
# Run unit tests (safe — performs no hardware writes)
swift test --disable-sandbox

# Verify localization parity
python3 script/check_localization.py

# UI-only debug preview without the privileged helper
FANLINE_SIGN_IDENTITY=- ./script/build_and_run.sh --preview

# Build a signed release app bundle into dist/Fannic.app
./script/build_and_run.sh --build

# Build, sign, install to /Applications/Fannic.app, and launch
./script/build_and_run.sh --install
```

### Release Packaging & Notarization

```sh
# 1. Install Python DMG layout dependencies (one-time)
uv venv work/dmg-inspection-env
uv pip install --python work/dmg-inspection-env/bin/python3 -r script/requirements-dmg.txt

# 2. Build and sign with your Developer ID Application certificate
FANLINE_RELEASE_SIGN=1 ./script/build_and_run.sh --build

# 3. Package and sign dist/Fannic-<version>-arm64.dmg
FANLINE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./script/package_dmg.sh

# 4. Optional: Notarize and staple via local macOS Keychain profile
./script/notarize_dmg.sh
```

> Never commit certificates, private keys, or credentials to git. Run `./script/notarize_dmg.sh --help` for one-time `xcrun notarytool store-credentials` setup.

---

## FAQ

<details>
<summary><strong>Why does launch at login say to move Fannic to Applications?</strong></summary>

macOS `SMAppService` requires the app bundle to live in `/Applications` (or `~/Applications`) to reliably register a login item. Drag `Fannic.app` into **Applications**, relaunch it from there, and launch at login will work automatically.
</details>

<details>
<summary><strong>Does System Automatic use Fannic's curve or Apple's?</strong></summary>

Apple's. In **System Automatic**, Fannic completely hands fan control back to macOS and does not write fan targets.
</details>

<details>
<summary><strong>Why does Fannic need a privileged helper for fan control?</strong></summary>

Reading sensors works read-only, but writing fan target RPMs to `AppleSMC` requires root privileges on macOS. Isolating SMC writes inside an `SMAppService` LaunchDaemon keeps the GUI app unprivileged and ensures fail-safe recovery even if the UI crashes.
</details>

<details>
<summary><strong>Can I disable automatic update checks completely?</strong></summary>

Yes. Turn off **Automatically check for updates** under **Settings → General**. When disabled, Fannic makes zero network requests unless you explicitly click **Check for Updates**.
</details>

---

## Contributing & Security

- **Contributing:** Pull requests and issues are welcome—please read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- **Security:** Please report vulnerabilities privately via [GitHub Security Advisories](https://github.com/HanryYu/Fannic/security/advisories/new). See [SECURITY.md](SECURITY.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md) for version history.

---

## License

Fannic is free software released under the **[GNU General Public License v3.0](LICENSE)** (`GPL-3.0`).

You are free to use, study, modify, and redistribute this software under the terms of the GPLv3. Any distributed derivative works must also be licensed under the GPLv3 with corresponding source code made available.

---

<p align="center">
  <sub>Apple, macOS, MacBook, and SF Symbols are trademarks of Apple Inc. Fannic is an independent open-source project and is not affiliated with Apple.</sub>
</p>
