# Known Issues & Risk Register

Found in a full code read of `b56176f` (2026-12-08). Nothing here was confirmed on hardware.
Items marked **(hypothesis)** need a test on a real Mac. Line numbers refer to that commit.

When you fix an item, delete it here in the same commit. When you find one, add it.

Priority: **P0** fans can be left wrong, or thermal control silently stops · **P1** correctness
or UX bug · **P2** security, architecture, performance, or hygiene.

---

## P0: safety

### P0-1. Crashes and `kill -9` leave fans forced until the next launch
Quit, logout, `kill` (SIGTERM), Ctrl-C and SIGHUP now go through `applicationShouldTerminate`,
which queues a `reset` and waits for it (up to 20 s; `App/FanControlApp.swift`). **Still open:**
a crash or `kill -9` can't run any code, so the fans stay forced (and `Ftst` stays 1 on Apple
Silicon) until the app is launched again: on its first sample it releases fans it finds forced
while it isn't forcing them. If a slow Apple Silicon unlock is still running when the user quits,
the 20 s limit can expire before the reset runs.
**Fix in progress (Phase 3, unverified on hardware):** `fancontrold`, registered with
`SMAppService.daemon`, resets the fans when its 5 s lease isn't renewed or the app's XPC
connection closes, and on its own start. It covers a crash or `kill -9` only once the user has
approved the daemon (System Settings ▸ Login Items); with the setuid helper fallback the gap
remains. Hardware checks: approve the daemon, force a fan, `kill -9` the app → Auto within ~5 s;
reboot with fans forced → Auto after login.

Hardware run on an M1 Pro (MacBookPro18,3, macOS 27.2.1), 2026-12-09: quit released both fans
about 1 s after the app exited; after `kill -9` the next launch released them within 1 s. SIGTERM
released the fans but then hung the app, because `terminate` was called from a main-queue block
that the `.terminateLater` wait couldn't leave. It now goes through `RunLoop.main.perform`
(re-tested on the M1 Pro: fans released and the app exited in about 1 s).

### P0-6. Release before sleep is unverified (hypothesis)
`systemWillSleep` queues a `reset` when the app may be forcing fans, and `systemDidWake` resets
the filters, the controller state and the sensor watchdog, releases fans still found forced, and
re-applies a manual setting. `NSWorkspace.willSleepNotification` doesn't wait for the reset, so
whether it lands before the system sleeps needs a test on hardware (any Apple Silicon Mac: force
a fan, sleep within 1 s, read `F0md` and `Ftst` after wake). If it doesn't, an
`IORegisterForSystemPower` handler that delays sleep until the reset returns would.

## P1: correctness and UX

| # | Location | Issue |
|---|---|---|
| P1-4 | `Core/SMC.swift` `setFanMode` | Per-fan Auto on Apple Silicon (`smc-helper set <n> 0`) leaves `Ftst=1`; only `reset` clears it. The app now sends `reset` when the last manual fan goes back to Auto, so it no longer leaves `Ftst=1` with every fan in Auto, but a mixed Manual/Auto state still has `Ftst=1`. *(Hypothesis: macOS may not fully resume control of the Auto fan while `Ftst=1`. An idle run on an M1 Pro was inconclusive: the normal idle curve there is 0 RPM, and `get` doesn't report `Ftst`. Repeat under `tools/thermal-load` with a way to read `Ftst`.)* |

## UI

Found by code review. Items marked **(hypothesis)** need a screenshot from a real Mac to confirm.
The target phase is in brackets.

| # | Location | Issue |
|---|---|---|
| UI-14 | All views | Partly fixed in Phase 5: text styles instead of tiny point sizes, no `minimumScaleFactor`, standard (focusable) buttons, labels and values on the fan gauge, sliders and status. Still missing: a VoiceOver summary of the chart, and a keyboard-navigation pass on hardware. |
| UI-16 | `TempHistoryChartView` "Now" row | Shows "Fan target 0.0%" while fans are forced, until the first 30 s history sample. Use the live value. [Phase 5] |

## P2: security, architecture, performance, hygiene

- **P2-1 Privilege model.** Phase 3 adds `fancontrold` (`SMAppService.daemon` + XPC): one SMC
  queue, argument validation shared with the helper (`Shared/SMCService.swift`), and a client
  code-signing requirement. **Open:** (a) with `TEAM_ID` unset (ad hoc builds) the requirement is
  only `identifier "com.pair.FanControl"`, which any local process can satisfy, so release builds
  must pass `TEAM_ID`; (b) the setuid helper stays as a fallback until the daemon is verified on
  hardware, and any local user can still run it to force fans. Remove `Helper/` once the daemon
  is confirmed.
- **P2-2 Cost.** With the daemon, status reads are XPC calls instead of a process spawn per
  second. The setuid fallback still spawns one.
- **P2-5 Structure.** `FanViewModel` is still a ~950-line object (IPC, ownership, sleep and
  termination, settings) and isn't `@MainActor`. The rules pipeline (`RuleController`) and history
  storage (`HistoryStore`) are now separate; ownership and settings remain to be split out.
- **P2-6 Test coverage.** `swift test` covers the rules pipeline, rule decoding, history storage,
  `FanMath`, `ThresholdLatch`, the write coalescer, `HelperProcess`, `TemperatureFilter`,
  `SensorWatchdog` and SMC value decoding. The ownership logic (manual vs rules vs system, sleep,
  watchdog release) still lives in `FanViewModel` and can't be tested yet.
- **P2-7 Build and identity.** Bundle id stays `com.pair.FanControl` (the user's choice).
  `build.sh` now makes an `.icns`, signs every binary with the hardened runtime and a timestamp,
  and notarizes and staples when `NOTARY_PROFILE` is set (untested: needs the user's Developer
  ID). `SECURITY.md` and `.github/SECURITY.md` are still unedited GitHub templates (Phase 6).
- **P2-9 Stale docs and comments.** FORK_CHANGELOG gives the plot height as both 320 and
  240 pt. The README's claim about quitting is covered in P0-1. The README doesn't describe the daemon yet (Phase 6).
- **P2-10 Not App-Sandboxed.** Still open after Phase 3: the sandbox can only be turned on once
  the setuid helper fallback is removed (see P2-1). There's no entitlements file; `build.sh` signs with
  `--options runtime` only. Nothing runs in the kernel (no kext), but the GUI app has a full user's
  privileges. The sandbox can't be enabled with the setuid helper design: it would block the app's
  IOKit access to AppleSMC, running the setuid helper (child processes inherit the sandbox), and the
  AppleScript administrator authorization. The fix is part of Phase 3: a sandboxed app with no
  network or file entitlements, which talks only to the root daemon over XPC through an
  app-group-prefixed Mach service. See `docs/ROADMAP.md` Amendment A.3.
