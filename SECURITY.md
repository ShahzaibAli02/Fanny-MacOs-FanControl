# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 3.x | Yes |
| < 3.0 | No |

## Reporting a vulnerability

Please report privately through GitHub: open this repository's **Security** tab and choose
**Report a vulnerability**. Don't open a public issue for a security problem.

Expect an acknowledgement within 7 days. If the report is accepted, a fix is prepared privately
and released before the details are published, with credit if you want it. If it is declined, you
get the reason.

## What runs with privileges

Fan Control changes fans through the System Management Controller (SMC), which needs root.

- **`fancontrold`** (preferred): a launchd daemon registered by the app with `SMAppService` and
  approved by the user in System Settings › Login Items. It runs as root with the hardened runtime.
- **`smc-helper`** (fallback): a setuid-root command-line tool inside the app bundle, set up once
  with the administrator password. It will be removed once the daemon is verified on hardware.

Nothing runs in the kernel. Both use the existing AppleSMC IOKit interface.

## Threat model

**Assets:** the fans and the Mac's thermal safety; the root processes.

**Protections**
- **Who may connect:** the daemon accepts an XPC connection only from a client matching its
  code-signing requirement. With `TEAM_ID` set at build time this is "anchor apple generic,
  identifier `com.pair.FanControl`, signed by that team". Without it (development builds) only the
  identifier is checked, which any locally signed binary could claim: **don't distribute builds
  made without `TEAM_ID`.**
- **Minimal surface:** four operations (read status, set one fan, reset all, renew the lease).
  Every argument is validated: fan index below the reported fan count (at most 10), mode 0 or 1,
  a positive RPM. The daemon writes no files and never runs a shell or other program.
- **Fail safe:** the daemon resets the fans when it starts, when the client's lease (at most 5 s)
  runs out, and when the client disconnects, and retries a failed reset. A hung, crashed or
  malicious client therefore can't leave the fans forced for long.
- **Helper fallback:** `smc-helper` validates the same arguments, writes only JSON or one status
  line to stdout, and is setuid root, so any local user who can run it can change the fans. This is
  the main reason it is being replaced by the daemon.

**Known limits** (also in [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md))
- The app is not App-Sandboxed while the setuid fallback exists.
- A client allowed to connect can still set a low fan speed; macOS's own thermal protection
  (throttling and shutdown) stays in place underneath.
