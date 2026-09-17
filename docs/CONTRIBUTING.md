# Development notes

## Scope boundaries

The app owns preferences, profile editing, and rendering. The helper owns every hardware write, lease deadline, and control-loop decision. The Foundation core does not know IOKit, AppKit, XPC, or wall-clock scheduling.

Test hardware changes with injected operations first. Merely compiling an AppleSMC key does not prove compatibility on a new machine. Record actual mode/target readback, timeout behavior, recovery outcome, model, and OS before expanding support claims.

## Local commands

```sh
./script/build_and_run.sh --preview   # UI-only development, no daemon
./script/build_and_run.sh --verify    # signed release app + bundled service
./script/build_and_run.sh --logs
swift test --disable-sandbox
```

To regenerate the original curve artwork used for the app icon:

```sh
mkdir -p work
swift script/make_icon.swift "$PWD/work/AppIcon.iconset" "$PWD/Resources/AppIcon.icns"
```

## Review checklist

- Keep drafts independent from the running profile.
- Keep the temperature source explicit. Unknown readings must remain unknown.
- Validate data size, structure, finite numbers, profile IDs, point IDs, monotonicity, and hardware bounds at their owning boundaries.
- Never silently install/register a privileged service from a build or launch path.
- Every control failure must preserve the helper's recovery responsibility until automatic mode is verified.
- UI tests use isolated profile directories and do not write production preferences.
- Keep menu labels short, keyboard actions discoverable, and light/dark colors semantic.
- Do not commit build output or development caches. Public releases need separate signing/notarization and hardware validation.
