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
**Fix:** the Phase 3 daemon with a lease watchdog that resets to Auto when the app goes quiet
(see P2-1).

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
| UI-5 | `TempHistoryChartView.swift:354,449-450,490` | `String(format:)` ignores the locale: fr/de/es get "." instead of ",". Celsius only, no °F. Use `MeasurementFormatter`, and keep storing °C. [Phase 5] |
| UI-6 | `TempHistoryChartView.swift:338` | The x-axis forces a 24-hour clock, and the 24 h window shows no dates. [Phase 5] |
| UI-7 | Chart line marks | Lines connect across gaps (app closed, sleep), so straight lines span hours with no data. Break the series on any gap longer than 90 s. [Phase 5] |
| UI-8 | `TempHistoryChartView.swift:285` | The caption says "blue fan target", but the line is cyan and solid; FORK_CHANGELOG says dashed. [Phase 5] |
| UI-9 | `SpinningFanView.swift:134,161` | Blade and hub geometry use fixed point offsets tuned for 80 pt, but the view is drawn at 88 and 140 pt, so the shape doesn't scale. **(hypothesis)** [Phase 5] |
| UI-10 | `SpinningFanView` | The animation pauses whenever the app is inactive, so a visible but unfocused window shows a stopped fan while RPM changes. Pause on window occlusion instead. [Phase 5] |
| UI-12 | `Views/ContentView.swift` | The authorization prompt sits below the history chart, so on first launch it's below the fold. [Phase 5] |
| UI-13 | `ContentView` header with `HiddenTitleBarWindowStyle` | The compact header may overlap the traffic-light buttons. **(hypothesis)** [Phase 5] |
| UI-14 | All views | No accessibility labels or values anywhere. Plain-style preset buttons have no focus ring, and text shrinks to about 6 pt. [Phase 5] |
| UI-16 | `TempHistoryChartView` "Now" row | Shows "Fan target 0.0%" while fans are forced, until the first 30 s history sample. Use the live value. [Phase 5] |
| UI-15 | `FanViewModel.rules` `didSet` | Every tick of a rule slider re-encodes all rules and writes them to UserDefaults. Debounce the save. [Phase 4] |

## P2: security, architecture, performance, hygiene

- **P2-1 Privilege model.** The setuid-root helper is written in Swift, links Foundation, and any
  local user can run it, so any local user can force fans to minimum. Setuid binaries that link
  Foundation have a history of being attacked through environment variables and similar inputs.
  Authorization is also lost whenever the app bundle is replaced. Target model:
  **`SMAppService.daemon` + XPC** (macOS 13+). The daemon verifies the client's code-signing
  requirement, keeps one persistent SMC connection, serializes writes, and owns a
  watchdog (fixes P0-1).
- **P2-2 Cost.** One process spawn plus `IOServiceOpen` every second. A daemon with a long-lived
  connection removes it.
- **P2-3 History persistence.** The whole 24 h array (up to 2,880 records) is JSON-encoded into
  UserDefaults every 30 s (`FanViewModel.swift:770-774`). Move it to Application Support, appending
  or as a ring buffer.
- **P2-4 Chart cost.** The view model publishes on every poll, so the chart rebuilds every point
  each second, although history only changes every 30 s. A `DateFormatter` is also created on every
  access (`TempHistoryChartView.swift:71-77`).
- **P2-5 Structure.** `FanViewModel` is a 1,000-line god object (IPC, control law, persistence,
  settings) and isn't `@MainActor`. The control law can't be tested. Split it into
  `HelperClient`, `ThermalController` (pure), `HistoryStore`, and `Settings`.
- **P2-6 Test coverage.** `swift test` covers `FanMath`, `ThresholdLatch`, the write coalescer,
  `HelperProcess`, `TemperatureFilter`, `SensorWatchdog` and SMC value decoding. The rest of the
  control pipeline (rule evaluation, deadband, slew limiter) and the ownership logic still live in
  `FanViewModel` and can't be tested until Phase 1 and Phase 4 extract them.
- **P2-7 Build and identity.** Bundle id is `com.pair.FanControl`. There's no `.icns`; the icon is
  loaded from a PNG at runtime. No notarization step. `SECURITY.md` and `.github/SECURITY.md` are
  still unedited GitHub templates. (Signing default and version source were fixed in Phase 0.)
- **P2-9 Stale docs and comments.** FORK_CHANGELOG gives the plot height as both 320 and
  240 pt. The README's claim about quitting is covered in P0-1. `Views/TempMetricCard.swift` is unused.
- **P2-10 Not App-Sandboxed.** There's no entitlements file; `build.sh` signs with
  `--options runtime` only. Nothing runs in the kernel (no kext), but the GUI app has a full user's
  privileges. The sandbox can't be enabled with the setuid helper design: it would block the app's
  IOKit access to AppleSMC, running the setuid helper (child processes inherit the sandbox), and the
  AppleScript administrator authorization. The fix is part of Phase 3: a sandboxed app with no
  network or file entitlements, which talks only to the root daemon over XPC through an
  app-group-prefixed Mach service. See `docs/ROADMAP.md` Amendment A.3.
