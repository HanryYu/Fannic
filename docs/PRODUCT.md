# Fanline product contract

Fanline is a native macOS fan utility: a library of temperature/RPM curves, a precise curve editor, and temporary overrides from the menu bar. The selected visual direction is the third concept: horizontal profile previews, a dominant chart, and a right-hand point inspector.

## Control states

- **System automatic** hands fan control back to Apple. It does not simulate Apple's policy.
- **Curve profile** interpolates a saved set of temperature/RPM points. Persistent profiles cannot be fixed-speed presets.
- **Temporary override** chooses speed first, then 5/15/30/60 minutes or until stopped. Expiration returns to system automatic. “Until stopped” still requires a healthy client lease.

Changing a draft never silently changes a running curve. Apply validates and sends the complete profile to the helper. Point temperatures are strictly ordered; speed is nondecreasing. Invalid, stale, or missing telemetry must never be converted to a low temperature.

## Temperature provenance

Apple does not publish one temperature input or the full factory fan policy. System automatic is the only mode that preserves that policy. Custom curves use identified built-in CPU/GPU thermal readings and disclose their origin; the app does not expose an arbitrary sensor picker or claim this is Apple's exact input. Unknown mappings disable custom control.

## Settings

A toolbar gear, menu-bar Settings item, and Command-comma open a native Settings window. General settings cover login launch, menu-bar content, temperature units, and monitoring interval. Control settings cover default temporary duration and service authorization/status. About exposes version, privacy, and the local hardware capability summary. Recovery safeguards are mandatory, not switches that can be disabled.

## Architecture and acceptance

- SwiftUI window, native menus/settings, and an independently testable Foundation core.
- Dedicated IOKit hardware layer. All privileged writes are isolated in a signed XPC LaunchDaemon with a bounded command interface and client identity validation.
- Serial hardware access, low-frequency snapshots, change-only UI updates, bounded profile data, no network/analytics, no always-running charts.
- Helper-owned deadlines and heartbeat leases, rollback on partial failure, automatic restoration on normal exit, client loss, sleep, invalid temperature, and critical thermal pressure. Hardware refusal is surfaced, never hidden as success.
- Test curves, persistence validation, leases, and safeguards; build and launch the actual app bundle; inspect chart, profile management, settings, and menu commands.

## Delivery milestones

1. Product contract and Swift package structure.
2. Validated curve core and tests.
3. Read-only hardware, privileged control service, and lifecycle safeguards.
4. Native editor, profiles, menu bar, and settings.
5. Build/signing scripts, documentation, release verification, and final fixes.

Hardware writes require user authorization through macOS. Local development validation must distinguish UI tests/read-only telemetry from privileged hardware tests. An untested OS/model combination is not claimed as supported.
