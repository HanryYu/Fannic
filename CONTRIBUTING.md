# Contributing to Fannic

Thanks for your interest in contributing to Fannic. Please review the architecture boundaries and workflow below before opening a pull request.

## Architecture Boundaries

- **`FanlineCore`** owns curve data models, interpolation, validation, persistence, and localization. It must remain pure Foundation—no AppKit, SwiftUI, IOKit, XPC, or wall-clock scheduling.
- **`Fanline`** (the GUI app) owns preferences, profile editing, UI rendering, and XPC client calls. Editing a draft must never silently mutate an active running profile.
- **`FanlineHardware` & `CSMC`** own serial AppleSMC/IOKit reads and the narrow Codable XPC protocol.
- **`FanlineHelper`** owns all privileged hardware writes, lease deadlines, safety fallbacks, and recovery state.

## Safety Rules

- Keep temperature provenance explicit. Missing, stale, or out-of-range readings must never fall back to a synthetic value.
- Validate document size, structure, finite numbers, profile/point IDs, monotonic curve rules, and hardware RPM bounds at every boundary.
- Never register or install the privileged LaunchDaemon automatically from build or launch scripts; service authorization must always be user-initiated in Settings.
- Every control failure must preserve the helper's recovery responsibility until System Automatic mode is verified by readback.
- Test hardware logic with injected fake operations first. Compiling an AppleSMC key does not prove compatibility on real hardware.

## Local Development Workflow

```sh
# Run all unit tests (safe; performs no hardware writes)
swift test --disable-sandbox

# Check English / Simplified Chinese localization parity
python3 script/check_localization.py

# Launch a UI-only debug build (no privileged helper)
FANLINE_SIGN_IDENTITY=- ./script/build_and_run.sh --preview

# Build a locally signed release bundle
./script/build_and_run.sh --build
```

## Privacy & Credentials Hygiene

- **Never commit** certificates, private keys, provisioning profiles, Apple IDs, Team IDs, app-specific passwords, Keychain profiles, or machine-specific diagnostic logs.
- Pass signing identities via `FANLINE_SIGN_IDENTITY` and store notarization credentials exclusively in your local macOS Keychain via `xcrun notarytool store-credentials`.
- Keep all code comments, documentation, issue reports, and commit messages in English. User-facing UI strings must be localized in both `en.lproj` and `zh-Hans.lproj`.

## Pull Requests

1. Fork the repository and create a topic branch from `main`.
2. Write clear, focused commits in English (Conventional Commits style preferred, e.g., `fix(editor): ...`, `feat(menu): ...`).
3. Ensure `swift test --disable-sandbox` and `python3 script/check_localization.py` pass cleanly.
4. Clearly note what was verified via unit tests vs. real hardware (including Mac model and macOS version if hardware-tested).
