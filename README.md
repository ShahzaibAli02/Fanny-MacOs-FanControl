# Fan Control for macOS

A native SwiftUI app that shows and controls your Mac's fans, on Apple Silicon and Intel.
It is built to be safe first: whatever happens to the app, the fans go back to macOS's own
automatic control.

> Screenshots below show an earlier version of the interface. They will be replaced after the
> redesigned version is checked on hardware.

![Main window](screenshot.png)

---

## Features

- **Live readings:** each fan's speed in a ring gauge around an animated fan, plus CPU, GPU and
  battery temperatures in your preferred unit.
- **Always clear who is in control:** a status pill shows **macOS**, **Manual** or **Rules**,
  in the window and in the menu bar.
- **Manual control:** Auto or Manual per fan, a speed slider, and presets (Min, 20%, 50%, 80%, Max).
  Linked fans follow the same percentage of their own range.
- **Rules:** threshold rules ("if CPU ≥ 75 °C, run the fans at 80%") or curve rules (a linear
  ramp between two temperatures), each with a small preview. The highest demand wins, and the
  fans go back to macOS when no rule needs them.
- **Calm response:** cooling hysteresis, a deadband, a cooling confirmation and rise/fall rate
  limits stop the fans from hunting. Hysteresis and the cooling confirmation only slow the fans
  down, never up. Below 90% demand, a small rise can stay inside the deadband and a larger one
  ramps at the rise rate (6 %/s by default); a demand of 90% or more skips both. Tune it in **Settings › Fan response**.
- **History:** a chart of temperatures and the fan target over the last hours (up to 24 h).
- **Menu bar panel:** owner, a mini gauge per fan, temperatures and presets.
- **Native look:** Light and Dark mode, system materials (Liquid Glass on macOS 26), Reduce
  Motion and VoiceOver support.
- **Languages:** English, French, German, Spanish and Simplified Chinese. English and French are
  checked; the others still need a native speaker's review.

## Safety

The fans go back to macOS automatic control when:

- you press **Reset**, or put the last manual fan back to **Auto**;
- you turn the rules off;
- you quit the app (including logout, `kill` and Ctrl-C);
- the app crashes or is force-quit: **with the privileged service approved**, it releases the fans
  within about 5 seconds. With the older helper fallback, the fans stay as they were until Fan
  Control is opened again, which releases them;
- temperature readings stop for 10 seconds;
- the Mac goes to sleep;
- a fan write fails (three failures in a row also turn the rules off).

The app never claims to reproduce Apple's own fan curve, which is private.
See [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md) for what is not yet verified on hardware.

## Requirements

- macOS 14 Sonoma or later, on Apple Silicon or Intel.
- To build: the Swift compiler from Xcode or the Xcode Command Line Tools.

## Build

```bash
./build.sh
```

This builds a Universal 2 `Fan Control.app` and a `Fan Control.dmg` (or a ZIP if a disk image
can't be made). Useful settings:

| Variable | Default | Use |
|---|---|---|
| `ARCHS` | `arm64 x86_64` | `ARCHS=arm64` builds faster. |
| `SIGNING_IDENTITY` | `-` (ad hoc) | Your "Developer ID Application" identity for distribution. |
| `TEAM_ID` | unset | Your Team ID. The privileged service then accepts only your signed app. |
| `NOTARY_PROFILE` | unset | A `notarytool` keychain profile: notarizes and staples the app and DMG. |

A distributable build:

```bash
TEAM_ID=ABCDE12345 SIGNING_IDENTITY="Developer ID Application: Your Name (ABCDE12345)" NOTARY_PROFILE=fancontrol ./build.sh
```

Run the unit tests (control logic only) with `swift test`.

## First launch

1. Open **Fan Control.app** (move it to Applications first).
2. Click **Authorize & Enable Fan Adjustments**. The app registers its privileged service, and macOS asks you to allow it
   in **System Settings › General › Login Items**. Allow it there; the app picks it up on its own.
3. If the service can't be registered (for example an ad hoc build), the app offers the older
   helper instead, which asks for your administrator password once.

Reading temperatures and fan speeds needs no permission. Changing the fans does.

## How it works

```
Fan Control.app ── XPC ──▶ fancontrold (root, launchd)  ──▶ AppleSMC
       └──────── fallback ──▶ smc-helper (setuid root) ──┘
```

- **`fancontrold`** is registered with `SMAppService`. It accepts only the Fan Control app (by
  code signature), serializes every SMC write, and holds a lease: if the app stops renewing it
  for 5 seconds, or disconnects, the service resets the fans. It also resets them when it starts.
- **`smc-helper`** is the older fallback, used until the service is verified on hardware.
- Nothing runs in the kernel: the app uses the existing AppleSMC interface.

Code layout and design rules are in [CLAUDE.md](CLAUDE.md); the plan is in
[docs/ROADMAP.md](docs/ROADMAP.md).

## Changelog and history

- [CHANGELOG.md](CHANGELOG.md): changes by version.
- [docs/FORK_CHANGELOG.md](docs/FORK_CHANGELOG.md): the detailed record of this fork's earlier
  work, kept as written for the upstream maintainers.
- [docs/LOCALIZATION.md](docs/LOCALIZATION.md): translations.

## Security

See [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE). This is a fork of
[ShahzaibAli02/Fanny-MacOs-FanControl](https://github.com/ShahzaibAli02/Fanny-MacOs-FanControl).
