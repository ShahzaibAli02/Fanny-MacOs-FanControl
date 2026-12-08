# Known Issues & Risk Register

Found in a full code read of `b56176f` (2026-12-08). Nothing here was confirmed on hardware.
Items marked **(hypothesis)** need a test on a real Mac. Line numbers refer to that commit.

When you fix an item, delete it here in the same commit. When you find one, add it.

Priority: **P0** fans can be left wrong, or thermal control silently stops · **P1** correctness
or UX bug · **P2** security, architecture, performance, or hygiene.

---

## P0: safety

### P0-1. Nothing releases control on quit, crash, or kill
`App/FanControlApp.swift:96-98`. Quit only calls `terminate`. There's no
`applicationWillTerminate` / `applicationShouldTerminate` anywhere. The README says "Closing the
application will also automatically release manual control overrides", which isn't true. After a
quit, crash, or force-quit, fans stay forced at the last RPM, which can be minimum RPM under load.
On Apple Silicon `Ftst` stays at 1, so `thermalmonitord` stays locked out.
**Fix:** a termination hook that runs `reset` synchronously, with a timeout. To cover crashes and
`kill -9`, a privileged daemon with a heartbeat watchdog that resets to Auto when the app goes quiet
(see P2-1).

### P0-2. The temperature jump filter can freeze a reading permanently
`ViewModels/FanViewModel.swift:666-684`. A sample more than 25 °C (battery: 8 °C) away from
`previous` is rejected, and `previous` isn't updated. If the real temperature really moves that
far, for example a fast all-core spike on Apple Silicon or a cold or hot wake from sleep, **every
later sample is rejected too**. The value latches, and the rules engine never sees the heat.
**Fix:** accept the new level after N consecutive consistent samples, or bound the rate instead of
rejecting. Reset the filter on wake.

### P0-3. Polling stops during menu tracking and slider drags, and App Nap throttles it
`ViewModels/FanViewModel.swift:233-241`. `Timer.scheduledTimer` runs only in the default run-loop
mode, so it doesn't fire while the menu-bar menu is open or a slider is being dragged (event
tracking mode). There's no `ProcessInfo.beginActivity`, so App Nap can stretch the 1 s cadence
when the app is hidden. Thermal control pauses in either case.
**Fix:** `RunLoop.main.add(timer, forMode: .common)` or a `DispatchSourceTimer` off the main thread,
plus `beginActivity(options: .userInitiatedAllowingIdleSystemSleep, …)` while rules or manual
control are active.

### P0-4. Helper writes run concurrently and out of order
`ViewModels/FanViewModel.swift:312-394`. Every `setFanMode` / `resetAll` call spawns its own helper
process on a global queue, with no serialization. On Apple Silicon one unlock can block for about
38 s (`Core/SMC.swift:517-551`), so the rules engine, which can command every second, piles up
concurrent setuid processes that race on `Ftst` and the mode keys. A `set` that's still in flight
can land **after** a `reset` and re-force the fan.
**Fix:** one serial command queue (or actor) that coalesces commands, keeping only the latest
target per fan, and that cancels queued sets when a reset arrives.

### P0-5. Helper hangs and sensor loss aren't handled
`ViewModels/FanViewModel.swift:256-310`. `waitUntilExit()` has no timeout. If the helper hangs,
`isStatusUpdateInProgress` stays true and polling stops for good. If decoding fails, the stale
values stay on screen with no indicator, and `evaluateRules` just doesn't run, so fans stay at
whatever was last forced.
**Fix:** a timeout plus termination; a "data stale" UI state; fall back to Auto after N seconds
without valid sensor data while the app is controlling the fans.

### P0-6. Sleep and wake aren't handled (hypothesis)
There are no `NSWorkspace.willSleepNotification` / `didWakeNotification` handlers. If the SMC resets
fan modes across sleep, the engine's dedupe (`lastSetSpeedPercent`, `FanViewModel.swift:612-616`)
believes the old command still applies and won't send it again. P0-2 can also latch right after
wake. **Fix:** on wake, reset the filters and controller state and force a re-apply. Consider
releasing to Auto before sleep.

## P1: correctness and UX

| # | Location | Issue |
|---|---|---|
| P1-1 | `FanViewModel.swift:326-334, 373-381` | The helper's exit status and output are ignored for `set` and `reset`, so failures never reach the user. |
| P1-2 | `FanViewModel.swift:338-350` | Switching a fan to Manual drops it straight to **minimum RPM**. It should start from the current RPM or target. |
| P1-3 | `FanViewModel.swift:352-362` | With linked fans, the initiating fan's raw RPM is applied to every fan and then clamped. It should apply the same *percentage* (also noted in FORK_CHANGELOG). |
| P1-4 | `Core/SMC.swift:330-365` | Per-fan Auto on Apple Silicon leaves `Ftst=1`; only `reset` clears it. *(Hypothesis: macOS may not fully resume control until `Ftst=0`.)* `Ftst` should drop to 0 once every fan is auto. |
| P1-5 | `Helper/main.swift:39-42`, `Core/SMC.swift:215-222` | **Fanless Macs:** if `FNum` is missing or 0, `getValue` returns nil (the zero filter) and the helper prints `{}`. `SystemStatusJSON` needs `fans`, so decoding fails and the UI shows "Reading SMC registers…" forever, with no temperatures. |
| P1-6 | `Core/SMC.swift:215-222` | An all-zero payload is treated as "no value", but 0 RPM (fans stopped at idle on AS) and target 0 are legitimate. Today `?? 0` hides this, but it's fragile. |
| P1-8 | `FanViewModel.swift` (no ownership model) | Manual changes and menu "Manual: X%" presets while the rules engine is on get silently overwritten at the engine's next command change. Needs an explicit owner: macOS, Manual, or Rules. |
| P1-9 | `App/FanControlApp.swift:110-118` | `openMainWindow` now picks the titled main window rather than `windows.first` (which on macOS 27 was the menu bar extra's glass window, logging "makeKeyWindow … canBecomeKeyWindow returned NO"). It still can't reopen a main window that SwiftUI has destroyed, which may happen in accessory mode *(hypothesis)*. Use `openWindow(id:)`. |
| P1-10 | `Views/FanControlRow.swift:336-347` | The mode picker only has tags 0 and 1. Apple Silicon can report mode 3, and then nothing is selected. Map modes through `FanMode.isAutomatic`. |
| P1-11 | `Core/SMC.swift:392-411` | The Intel `FS!` bitmask is hand-coded for fans 0 and 1 only. Use `mask \| (1<<id)` / `mask & ~(1<<id)`. |
| P1-12 | `Core/SMC.swift:231-263` | Signed fixed-point types (`sp78` and others) are decoded as unsigned, so negative values are wrong. Cosmetic today. |
| P1-14 | `FanViewModel.swift:636-645` | Errors from autostart (`SMAppService`) registration are swallowed. |
| P1-15 | `Views/RulesEngineView.swift:69` | `.padding(.horizontal, 24)` is hard-coded and ignores the compact layout. |
| P1-16 | `FanViewModel.swift:475-476`, `evaluateRules` | **Threshold rules hunt when the temperature idles near the threshold.** Cooling hysteresis is measured from the last *peak*, not from the rule's threshold. Seen on an M1 Pro (macOS 27.2.1) with "CPU ≥ 50 °C → 80%" while the CPU read 46–51 °C (the max of ~15 noisy keys): a 51→46 dip releases the rule, the command falls at the fall rate, the next ≥50 reading re-arms it, and the fans cycled between about 58% and 80% every 15–30 s. Fix: latch each threshold rule, on at ≥ threshold and off only at ≤ threshold − hysteresis, in the pure control code with unit tests. |

## UI

Found by code review. Items marked **(hypothesis)** need a screenshot from a real Mac to confirm.
The target phase is in brackets.

| # | Location | Issue |
|---|---|---|
| UI-1 | `Views/FanControlRow.swift`, menu presets in `App/FanControlApp.swift` | Fan controls stay enabled while the helper isn't authorized, so writes fail silently. Disable them and point to authorization. [Phase 2] |
| UI-2 | `FanControlRow` mode picker | A click isn't reflected until the next successful poll, which can take up to about 38 s during an Apple Silicon unlock. There's no pending state, so repeated clicks spawn more helper processes. [Phase 2] |
| UI-3 | `FanControlRow` slider | On switching to Manual, the slider starts from the Auto target (0 on Apple Silicon), so the label shows a negative percentage until the next poll. Fix with P1-2. [Phase 2] |
| UI-4 | `App/FanControlApp.swift` menu bar label | Digits aren't monospaced, so the label's width changes every second and shifts the other menu bar items. [Phase 2 or 5] |
| UI-5 | `TempHistoryChartView.swift:354,449-450,490` | `String(format:)` ignores the locale: fr/de/es get "." instead of ",". Celsius only, no °F. Use `MeasurementFormatter`, and keep storing °C. [Phase 5] |
| UI-6 | `TempHistoryChartView.swift:338` | The x-axis forces a 24-hour clock, and the 24 h window shows no dates. [Phase 5] |
| UI-7 | Chart line marks | Lines connect across gaps (app closed, sleep), so straight lines span hours with no data. Break the series on any gap longer than 90 s. [Phase 5] |
| UI-8 | `TempHistoryChartView.swift:285` | The caption says "blue fan target", but the line is cyan and solid; FORK_CHANGELOG says dashed. [Phase 5] |
| UI-9 | `SpinningFanView.swift:134,161` | Blade and hub geometry use fixed point offsets tuned for 80 pt, but the view is drawn at 88 and 140 pt, so the shape doesn't scale. **(hypothesis)** [Phase 5] |
| UI-10 | `SpinningFanView` | The animation pauses whenever the app is inactive, so a visible but unfocused window shows a stopped fan while RPM changes. Pause on window occlusion instead. [Phase 5] |
| UI-11 | `App/FanControlApp.swift` `onAppear` | Accessory mode is applied after the window appears, so the Dock icon flashes at launch. Apply it in `applicationWillFinishLaunching`. [Phase 2] |
| UI-12 | `Views/ContentView.swift` | The authorization prompt sits below the history chart, so on first launch it's below the fold. [Phase 5] |
| UI-13 | `ContentView` header with `HiddenTitleBarWindowStyle` | The compact header may overlap the traffic-light buttons. **(hypothesis)** [Phase 5] |
| UI-14 | All views | No accessibility labels or values anywhere. Plain-style preset buttons have no focus ring, and text shrinks to about 6 pt. [Phase 5] |
| UI-15 | `FanViewModel.rules` `didSet` | Every tick of a rule slider re-encodes all rules and writes them to UserDefaults. Debounce the save. [Phase 4] |

P1-1 (errors only shown in the authorization card) and P1-14 (the autostart toggle silently flips
back) are UI symptoms too.

## P2: security, architecture, performance, hygiene

- **P2-1 Privilege model.** The setuid-root helper is written in Swift, links Foundation, and any
  local user can run it, so any local user can force fans to minimum. Setuid binaries that link
  Foundation have a history of being attacked through environment variables and similar inputs.
  Authorization is also lost whenever the app bundle is replaced. Target model:
  **`SMAppService.daemon` + XPC** (macOS 13+). The daemon verifies the client's code-signing
  requirement, keeps one persistent SMC connection, serializes writes (fixes P0-4), and owns a
  watchdog (fixes P0-1).
- **P2-2 Cost.** One process spawn plus `IOServiceOpen` every second. A daemon with a long-lived
  connection removes it.
- **P2-3 History persistence.** The whole 24 h array (up to 2,880 records) is JSON-encoded into
  UserDefaults every 30 s (`FanViewModel.swift:770-774`). Move it to Application Support, appending
  or as a ring buffer.
- **P2-4 Chart cost.** The view model publishes on every poll, so the chart rebuilds every point
  each second, although history only changes every 30 s. A `DateFormatter` is also created on every
  access (`TempHistoryChartView.swift:71-77`).
- **P2-5 Structure.** `FanViewModel` is a 785-line god object (IPC, control law, persistence,
  settings) and isn't `@MainActor`. The control law can't be tested. Split it into
  `HelperClient`, `ThermalController` (pure), `HistoryStore`, and `Settings`.
- **P2-6 Test coverage.** CI and a `swift test` harness exist (Phase 0), but only `FanMath` is
  tested so far. The control pipeline and sample validation still live in `FanViewModel` and can't
  be tested until Phase 1 extracts them.
- **P2-7 Build and identity.** Bundle id is `com.pair.FanControl`. There's no `.icns`; the icon is
  loaded from a PNG at runtime. No notarization step. `SECURITY.md` and `.github/SECURITY.md` are
  still unedited GitHub templates. (Signing default and version source were fixed in Phase 0.)
- **P2-8 Deprecated API.** `kIOMasterPortDefault` (`Core/SMC.swift:169`) should be
  `kIOMainPortDefault`.
- **P2-9 Stale docs and comments.** A comment says "A read occurs every 1.5 seconds"
  (`FanViewModel.swift:677`); polling is 1.0 s. FORK_CHANGELOG gives the plot height as both 320 and
  240 pt. The README's claim about quitting is covered in P0-1. `Views/TempMetricCard.swift` is unused.
- **P2-10 Not App-Sandboxed.** There's no entitlements file; `build.sh` signs with
  `--options runtime` only. Nothing runs in the kernel (no kext), but the GUI app has a full user's
  privileges. The sandbox can't be enabled with the setuid helper design: it would block the app's
  IOKit access to AppleSMC, running the setuid helper (child processes inherit the sandbox), and the
  AppleScript administrator authorization. The fix is part of Phase 3: a sandboxed app with no
  network or file entitlements, which talks only to the root daemon over XPC through an
  app-group-prefixed Mach service. See `docs/ROADMAP.md` Amendment A.3.
