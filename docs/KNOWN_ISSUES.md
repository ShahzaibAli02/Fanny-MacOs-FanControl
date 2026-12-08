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
| P1-7 | `FanViewModel.swift:266-268`, `Core/SMC.swift:171-193` | stderr is piped into the same pipe as the JSON, and `SMC` prints diagnostics to **stdout**. Any diagnostic breaks decoding. |
| P1-8 | `FanViewModel.swift` (no ownership model) | Manual changes and menu "Manual: X%" presets while the rules engine is on get silently overwritten at the engine's next command change. Needs an explicit owner: macOS, Manual, or Rules. |
| P1-9 | `App/FanControlApp.swift:110-115` | `openMainWindow` uses `NSApplication.shared.windows.first`, which can be the status-bar window. Reopening is unreliable, especially in accessory mode. Use `openWindow(id:)` or keep a reference to the main window. |
| P1-10 | `Views/FanControlRow.swift:336-347` | The mode picker only has tags 0 and 1. Apple Silicon can report mode 3, and then nothing is selected. Map modes through `FanMode.isAutomatic`. |
| P1-11 | `Core/SMC.swift:392-411` | The Intel `FS!` bitmask is hand-coded for fans 0 and 1 only. Use `mask \| (1<<id)` / `mask & ~(1<<id)`. |
| P1-12 | `Core/SMC.swift:231-263` | Signed fixed-point types (`sp78` and others) are decoded as unsigned, so negative values are wrong. Cosmetic today. |
| P1-13 | `Localization/{en,fr,de,zh-Hans}.lproj` | The key "Run in accessory mode" is only in `es`. |
| P1-14 | `FanViewModel.swift:636-645` | Errors from autostart (`SMAppService`) registration are swallowed. |
| P1-15 | `Views/RulesEngineView.swift:69` | `.padding(.horizontal, 24)` is hard-coded and ignores the compact layout. |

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
- **P2-6 No tests, no CI, no project file.** Add unit tests for the pure controller logic, and a
  GitHub Actions `macos` runner that runs `build.sh` with `SIGNING_IDENTITY=-` as a compile gate.
- **P2-7 Build and identity.** The default `SIGNING_IDENTITY` is the upstream author's certificate.
  Version `2.0` is hard-coded in 3 places. Bundle id is `com.pair.FanControl`. There's no `.icns`;
  the icon is loaded from a PNG at runtime. `SECURITY.md` and `.github/SECURITY.md` are still
  unedited GitHub templates.
- **P2-8 Deprecated API.** `kIOMasterPortDefault` (`Core/SMC.swift:169`) should be
  `kIOMainPortDefault`.
- **P2-9 Stale docs and comments.** A comment says "A read occurs every 1.5 seconds"
  (`FanViewModel.swift:677`); polling is 1.0 s. FORK_CHANGELOG gives the plot height as both 320 and
  240 pt. The README's claim about quitting is covered in P0-1. `Views/TempMetricCard.swift` is unused.
