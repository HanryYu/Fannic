# Fannic Product Contract

Fannic is a native macOS fan utility built around a library of temperature/RPM curves, a precise curve and table editor, and timed overrides from the menu bar.

## Control States

- **System Automatic** hands fan control completely back to macOS. Fannic never claims to simulate Apple's factory fan policy.
- **Curve Profile** interpolates a validated set of temperature/RPM control points (2–12 points, strictly increasing temperatures, non-decreasing RPMs).
- **Temporary Override** sets a hardware-clamped fixed speed for 5, 15, 30, or 60 minutes, or until stopped. Expiration returns fans to System Automatic; "Until stopped" remains bound to an active client heartbeat lease.

Editing a draft never silently modifies a running curve. Applying changes validates and sends the complete profile to the helper. Missing, stale, or invalid telemetry is never coerced into a low temperature.

## Temperature Provenance

Apple does not publish a single temperature input or the algorithm behind its factory fan curve. System Automatic is the only mode that preserves Apple's factory policy. Custom curves use identified built-in CPU/GPU/SoC thermal readings and disclose the active source in the UI. Fannic does not expose arbitrary external or storage sensors as curve inputs, and disables custom control when built-in readings are unavailable.

## Settings & Visibility

Settings (`⌘,`, sidebar button, or menu bar) provide four focused panes:

- **General:** Launch at login, language (Follow System, English, Simplified Chinese), temperature unit (°C / °F), and refresh interval.
- **Display:** Menu Bar + Dock, Menu Bar only, or hidden (reopen via Finder/Spotlight), plus menu-bar metric readout with live preview.
- **Control:** Default temporary override duration, quick fixed-speed presets, and `SMAppService` control-service authorization/status.
- **About:** App version, privacy/license summary, profile library export, and active temperature provenance.

Core recovery safeguards are mandatory and cannot be disabled.

## Architecture Principles

- Pure SwiftUI + AppKit native interface backed by an independently testable Foundation core (`FanlineCore`).
- Dedicated IOKit/SMC hardware layer (`CSMC`, `FanlineHardware`) with all privileged writes isolated inside a signed XPC LaunchDaemon (`FanlineHelper`).
- Serial hardware access, bounded payloads, atomic profile persistence with recovery backups, zero network access, and zero analytics.
- Helper-owned lease deadlines, rollback on partial write failure, and automatic restoration on normal exit, client disconnect, sleep, stale/invalid temperature, or critical thermal pressure.
