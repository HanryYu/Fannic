# Security Policy

## Security Model

Because changing fan speeds on macOS requires privileged access to AppleSMC, Fannic strictly separates its user interface from hardware control:

- **Isolated Privileged Helper:** Only `FanlineHelper` (a macOS `SMAppService` LaunchDaemon) performs SMC writes. The main GUI app never writes to hardware directly.
- **Code-Signing Verification:** The XPC listener enforces a code-signing requirement derived from the helper's own signing team and the fixed app bundle identifier (`io.fanline.app`). Unsigned or mismatched clients are rejected.
- **Bounded IPC Protocol:** The helper exposes a single Codable request/reply endpoint with a 1 MiB payload ceiling.
- **Fail-Safe Recovery:** Before any hardware write, the helper records a root-owned dirty marker (rejecting symlinks and group/world-writable paths). Custom control requires explicit 12-second heartbeat leases from the app; exit, disconnection, sleep, invalid/stale sensors, or critical thermal pressure trigger automatic restoration to macOS System Automatic mode.
- **Verified Updates & Zero Telemetry:** Fannic collects no analytics or telemetry. Optional update checks only query GitHub Releases over HTTPS (`api.github.com` / `github.com`), verify code signatures (`codesign --verify --deep --strict`), and require matching signing Team Identifiers before replacing the installed app. Automatic update checks can be disabled in **Settings → General**.

## Supported Versions

| Version | Supported |
| ------- | --------- |
| 1.0.x   | Yes       |

## Reporting a Vulnerability

Please **do not** report security vulnerabilities through public GitHub issues.

Instead, report them privately via [GitHub Security Advisories](https://github.com/HanryYu/Fannic/security/advisories/new) with:

- A description of the vulnerability and its potential impact
- Steps to reproduce or a minimal proof of concept
- Affected macOS version and architecture (if relevant)

We will acknowledge receipt and work with you on a fix and coordinated disclosure.
