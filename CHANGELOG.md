# Changelog

All notable changes to Fannic are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.1] - 2026-12-16

### Performance
- Replaced 15 FPS CPU timer bitmap redraws of the menu bar fan icon with a GPU-composited Core Animation (`CALayer`) rotor overlay, automatically pausing when the display sleeps or the session is locked.
- Reduced idle `SMAppService` authorization status checks from every 2 seconds to once every 60 seconds, with immediate refresh on app activation, opening Settings, or helper connection errors.
- Scaled idle helper telemetry polling to follow the configured display refresh interval while preserving 2-second heartbeat leases during active fan control.

### Fixed
- Properly removed `NSWorkspace` sleep/wake notification observers during app shutdown.

## [1.0.0] - 2026-12-04

### Added
- Native SwiftUI macOS application for Apple Silicon and Intel Macs (macOS 14+).
- Interactive temperature-to-RPM curve editor with drag gestures, keyboard shortcuts, and an inline numeric table mode.
- Profile library with create, duplicate, rename, delete, and validated JSON import/export with atomic writes and recovery backups.
- Menu bar control panel supporting System Automatic, curve profiles, and timed fixed-RPM overrides (5/15/30/60 minutes or until stopped).
- Signed root XPC LaunchDaemon (`SMAppService`) with code-signing validation, 12-second heartbeat leases, dirty-state recovery, and cancellable Apple Silicon firmware handoff.
- Settings window covering login launch, Menu Bar / Dock visibility modes, Celsius/Fahrenheit units, polling interval, default override duration, and control-service management.
- Full English and Simplified Chinese (`zh-Hans`) localization with Follow System default and instant in-app language switching.
- Built-in GitHub Releases update checker, release notes preview, code-signing verification, and in-app updater.
- Default launch-at-login registration (when installed in Applications) and persistent menu bar visibility.
- Release packaging (`script/package_dmg.sh`) and Apple notarization helper (`script/notarize_dmg.sh`).
