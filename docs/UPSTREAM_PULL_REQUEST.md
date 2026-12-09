# Proposed upstream pull request

## Title

Safety-first fan control: privileged daemon with lease watchdog, tested control logic, native redesign

## Status

**Draft: hardware testing pending.** Every change compiles and passes the unit tests in CI
(`swift test` plus an arm64 `build.sh` on macOS). The privileged daemon and the redesigned
interface have not yet been run on a Mac. Earlier parts (control ownership, quit and `kill -9`
handling) were checked on an M1 Pro. The hardware results will be added here before this is
marked ready.

## Summary

**Safety**
- **Privileged daemon `fancontrold`**, registered with `SMAppService.daemon`, approved by the user
  in Login Items. It:
  - accepts only the signed app (XPC code-signing requirement);
  - serializes SMC writes;
  - resets the fans when it starts, when the app stops renewing a 5 s lease (hang, crash,
    `kill -9`), and when the app disconnects;
  - retries a failed reset.

  The setuid `smc-helper` stays as a fallback.
- Fans return to macOS on quit, logout, `kill` and Ctrl-C, on sleep, and after 10 s without valid
  sensor readings. The next launch also releases fans left forced.
- Temperature readings can no longer freeze after a large jump: a rise is accepted at once, a big
  fall after 3 consistent samples.
- Fan writes:
  - run one at a time, each with a time limit;
  - a `reset` drops any pending `set`, so a stale `set` can't land after it;
  - failures are shown, and three failed `set`s turn the rules off.
- The UI always shows who controls the fans: macOS, Manual or Rules.

**Control logic, unit-tested** (`Core/Control/`, Foundation only, 99 tests)
- The rules → command pipeline (`RuleController`):
  - hysteresis;
  - threshold latch;
  - highest demand wins;
  - deadband and cooling confirmation;
  - rise and fall rate limits;
  - emergency bypass at 90%.
- Owner transitions (`ControlOwnership`), temperature filter, sensor watchdog, write coalescer,
  helper process time limits, and SMC value decoding (signed `sp**` types, `FS!` bitmask).
- History moved from UserDefaults to a file in Application Support, migrated once.

**Interface**
- Native redesign: Light and Dark mode, design tokens, fan cards with ring gauges, rule cards with
  previews, a Settings window, and a menu bar panel.
- Liquid Glass on macOS 26 when built with Swift 6.2 or later.
- Temperatures in the user's unit and number format.
- Chart: gaps break the lines, dates in the 24 h view, live fan target, VoiceOver summary.
- The fan animation scales with its size and pauses when hidden or under Reduce Motion.
- A "no fans" state on fanless Macs.

**Build and project**
- `build.sh` changes:
  - builds the daemon and its launchd plist;
  - makes an `.icns` icon;
  - signs with a timestamp and checks the hardened runtime;
  - notarizes with `NOTARY_PROFILE`;
  - restricts the daemon to the maintainer's Team ID with `TEAM_ID`.
- macOS 14 minimum. CI with GitHub Actions. New `CHANGELOG.md` and `SECURITY.md` with a threat model.

## Not verified yet

- Daemon registration, approval and XPC on hardware. Release within ~5 s after `kill -9`. Fans on
  Auto after a reboot while forced.
- The redesigned UI in Light, Dark and compact layouts; screenshots to follow.
- Release before sleep.
- German, Spanish and Simplified Chinese strings need a native speaker's review.

## Notes for the maintainer

- The bundle id stays `com.pair.FanControl`; the daemon label is `com.pair.FanControl.daemon`.
- Build with your `TEAM_ID`. Without it, the daemon accepts any client with the app's identifier,
  which is fine for development only.
- Happy to split this into smaller PRs (safety, daemon, redesign) if that is easier to review.

## Hardware test plan

1. Manual: set each fan, then Reset; RPM drops back to the idle curve.
2. Rules: CPU load raises the fans promptly, cooling ramps down gently, rules return to Auto.
3. Quit, `kill` and Ctrl-C while forced → Auto. With the daemon approved: `kill -9` → Auto within
   ~5 s; reboot while forced → Auto after login.
4. Sleep and wake with rules on; menu open for 30 s under load; window hidden for 5 min.
5. Two-fan Mac with linked fans; a fanless MacBook Air shows "no fans".
6. Intel Mac if available.
