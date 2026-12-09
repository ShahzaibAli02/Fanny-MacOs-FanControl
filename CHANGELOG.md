# Changelog

## 3.0.0 (unreleased)

Not yet verified on hardware as a whole; see [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md).

### Safety
- **Privileged service (`fancontrold`)** registered with `SMAppService`: it accepts only the
  signed app, serializes SMC writes, and resets the fans when the app stops renewing its lease
  for 5 s, disconnects, crashes or is force-quit, and when the service starts (so after a reboot).
  A failed reset is retried every second.
- Quit, logout, `kill` and Ctrl-C release the fans first; the next launch releases fans left
  forced.
- Fans are released before sleep and on 10 s without valid temperature readings.
- Temperature readings can no longer freeze after a large jump.
- Fan writes go through one serial queue with a time limit; a stale `set` can't land after a
  `reset`. Every write failure is shown; three failed `set`s turn the rules off.
- The UI always shows who controls the fans: macOS, Manual or Rules.

### Control
- The rules pipeline (`RuleController`) and the owner transitions (`ControlOwnership`) are pure,
  unit-tested types (99 tests).
- Threshold rules use hysteresis; curve rules hold the temperature while cooling.

### Interface
- Native redesign: Light and Dark mode, design tokens, fan cards with ring gauges, rule cards with
  previews, a Settings window, and a menu bar panel with mini gauges.
- Liquid Glass on macOS 26; system materials before that.
- Temperatures in the user's unit and number format.
- The history chart breaks lines at gaps, shows dates in the 24 h view, uses the live fan target,
  and has a VoiceOver summary.
- The fan animation pauses when hidden and under Reduce Motion.
- Graceful "no fans" state on fanless Macs.

### Build
- `build.sh` builds the service, makes an `.icns` icon, signs with a timestamp, checks the
  hardened runtime, and notarizes when `NOTARY_PROFILE` is set. `TEAM_ID` restricts the service to
  your signed app.
- macOS 14 is the minimum. CI runs the unit tests and an arm64 build.
- History is stored in `~/Library/Application Support/com.pair.FanControl/history.json`
  (migrated once from the old preference).

## 2.0 and earlier

See [docs/FORK_CHANGELOG.md](docs/FORK_CHANGELOG.md) and the upstream project.
