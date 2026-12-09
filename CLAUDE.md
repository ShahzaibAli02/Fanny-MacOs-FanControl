# CLAUDE.md — macOS Fan Control

Native SwiftUI app that monitors and controls MacBook fans via the AppleSMC, on Intel and
Apple Silicon. Goal: **the safest, most reliable, most beautiful fan controller for macOS.**
Fork of `ShahzaibAli02/Fanny-MacOs-FanControl` (MIT). Origin: `jptorres26/MacOs-FanControl`.

The open defect and risk register is **`docs/KNOWN_ISSUES.md`**. Read it before changing
control, SMC, or helper code. Update it in the same commit that fixes or finds an issue.
The phased work plan is **`docs/ROADMAP.md`**: follow its standing procedure and keep its
phase status current.

---

## 1. Ground rules (read first)

1. **Safety beats features.** A fan controller that leaves fans forced low, or stops reacting
   to heat, is worse than no app. Every change must keep the invariants in §5.
2. **You cannot build or run this here.** The cloud container is Linux with no Swift toolchain,
   no macOS SDK, and no SMC. So:
   - Write code against **macOS 14 APIs** (the floor since Amendment A). `@Observable`,
     the two-parameter `onChange(of:) { old, new in }`, `ContentUnavailableView`,
     `chartXSelection`, and `.contentTransition(.numericText())` are all allowed. Anything newer
     (e.g. macOS 26 `glassEffect`) needs `if #available`. Check API availability yourself.
   - Never claim a change "works". Say what you checked by reading the code. Verification
     happens in CI (`.github/workflows/ci.yml`: `swift test` + `build.sh` on `macos-15-intel`, cross-compiling arm64) and on
     the user's Mac when it's attached through Remote Control (Bash with `_host`):
     `swift test`, `ARCHS=arm64 ./build.sh`, `open "Fan Control.app"`.
   - For a typecheck-only pass on a Mac:
     `swiftc -typecheck -parse-as-library Core/SMC.swift Core/Localization.swift Core/Control/*.swift Shared/StatusModels.swift Shared/FanControlXPC.swift ViewModels/*.swift Views/*.swift App/FanControlApp.swift`
3. **SMC behaviour is model-specific and largely undocumented.** Don't describe a guess as fact.
   Mark it as *hypothesis — needs hardware verification* and say which Mac or chip would confirm it.
4. **Don't claim to reproduce Apple's fan curve.** Apple's thermal policy and fan-to-zone mapping
   are private.

## 2. Build system (no Xcode project, no SPM)

`build.sh` calls `swiftc` directly, once per architecture, then `lipo`s the results into a
Universal 2 `Fan Control.app`. It assembles and signs the bundle with hardened runtime in a
temporary folder outside the source tree (an iCloud-synced checkout otherwise adds attributes
that make `codesign` fail), packages a DMG with `diskutil image create` (or `hdiutil` on older
macOS), falls back to a ZIP if both fail, and finally moves the signed `Fan Control.app` next
to the sources.

| Env var | Default | Notes |
|---|---|---|
| `SIGNING_IDENTITY` | `-` (ad hoc) | Pass a Developer ID identity for distribution. The DMG is only signed with a real identity. |
| `ARCHS` | `arm64 x86_64` | `arm64` builds faster. |
| `MACOS_DEPLOYMENT_TARGET` | `14.0` | This is the API floor (also `Package.swift`, README). |

- Source lists: `HELPER_SOURCES` = SMC, `SMCValueDecoding`, `Shared/StatusModels.swift`, `Shared/SMCService.swift`,
  `Helper/main.swift`. `DAEMON_SOURCES` = SMC, `SMCValueDecoding`, `Shared/*`, `Daemon/main.swift`.
  `APP_SOURCES` globs `ViewModels/ Views/ Core/Control/` but **lists `Core/*` and `Shared/*` files
  explicitly** (the app doesn't compile `SMCService`). A new `Core/` or `Shared/` file must be
  added to `build.sh` by hand.
- The app is compiled with `-parse-as-library`. The helper isn't: it uses top-level code in `main.swift`.
- The version lives only in **`VERSION`**. `build.sh` writes it into Info.plist and the DMG name;
  the UI reads `CFBundleShortVersionString`.
- **Tests:** `Package.swift` exists *only* to unit-test the Foundation-only code in `Core/Control/`
  (`swift test`, tests in `Tests/FanCoreTests/`). `build.sh` compiles `Core/Control/*.swift` into
  the app directly. Code in `Core/Control/` must import nothing but Foundation.
- **Localization check:** `python3 scripts/check_localization.py` (also run in CI).
- Bundle id `com.pair.FanControl`, which is also the UserDefaults domain.
- Dev-only `tools/thermal-load/` builds a bounded CPU and Metal stress generator (`./build.sh` in
  that folder). It's for tuning the control loop and never ships.

## 3. Architecture

```
┌──────────────── Fan Control.app (user, hardened runtime) ────────────────┐
│ App/FanControlApp.swift   AppDelegate (owns FanViewModel), scenes        │
│ ViewModels/FanViewModel   polling, ownership, persistence                │
│ ViewModels/FanBackend     DaemonBackend (XPC) | SetuidHelperBackend      │
│ Views/*                   SwiftUI + one Core Animation NSView            │
└──────┬─────────────────────────────────────────────────┬─────────────────┘
       │ XPC (approved daemon; lease renewed every poll)  │ Process() per call (fallback)
       ▼                                                  ▼
 Contents/MacOS/fancontrold (root, launchd,      Contents/MacOS/smc-helper (setuid root
 SMAppService.daemon; resets on start, on         after "Authorize"): get → JSON line,
 lease expiry after 5 s, on disconnect)           set/reset → "SUCCESS:/ERROR:" line
       └──────────────── Shared/SMCService ───────────────┘
                │ IOConnectCallStructMethod(selector 2)
                ▼
            AppleSMC (IOKit user client)
```

| File | Role |
|---|---|
| `App/FanControlApp.swift` | `AppDelegate`: owns `FanViewModel`, applies the activation policy before launch, releases the fans on quit/SIGTERM/SIGINT/SIGHUP (`.terminateLater`, 20 s limit). `WindowGroup(id: "main")`, and the `MenuBarExtra` menu and label as separate observed views. |
| `Core/SMC.swift` | Low-level SMC driver; **compiled into both binaries**. Reads/writes keys, runs the Intel `FS!` and Apple Silicon `Ftst` sequences. `getValue(_:allowZero:)` treats an all-zero payload as missing unless `allowZero` (fan count, RPMs) or a mode key. Based on exelban/Stats. |
| `Shared/StatusModels.swift` | `FanJSON`, `SystemStatusJSON`: the one definition for app, helper and daemon. |
| `Shared/SMCService.swift` | Privileged operations shared by helper and daemon: status (CPU = **max** valid key, GPU/battery = **first** valid, fanless → `"fans":[]`), `setFan` (validates `fanId < min(FNum, 10)`, mode 0/1, `rpm > 0`), `reset`. |
| `Shared/FanControlXPC.swift` | Daemon label `com.pair.FanControl.daemon`, lease constants (renew ≤ 2 s, max 5 s), `FanControlDaemonProtocol`. |
| `Daemon/main.swift` | `fancontrold`: XPC listener with the client code-signing requirement from its embedded Info.plist (`FCClientRequirement`, from `TEAM_ID` in `build.sh`), serial SMC queue, lease timer, reset on start, on lease expiry and on client disconnect. |
| `Helper/main.swift` | Legacy setuid CLI over `SMCService` (`get`/`set`/`reset`). Fallback until the daemon is verified on hardware. |
| `ViewModels/FanBackend.swift` | `FanBackend` protocol; `DaemonBackend` (XPC with time limits, `SMAppService.daemon`) and `SetuidHelperBackend` (`HelperProcess`). |
| `Core/Control/TriggerRule.swift` | `TriggerRule` (threshold or curve; tolerant `Decodable`; persisted as `triggerRules`). |
| `Core/Control/RuleController.swift` | The rules → command pipeline below: `ResponseSettings`, `RuleEvaluator`, `RuleController.evaluate` → `RuleCommand` (unit-tested). |
| `Core/Control/TempRecord.swift` | History sample: cpu, gpu, battery, and `fanTargetPercent` (highest across fans). |
| `Core/Control/HistoryStore.swift` | History file `~/Library/Application Support/<bundle id>/history.json` (atomic background writes), one-time migration from the `tempHistory` key, sample cleaning on load (unit-tested). |
| `ViewModels/FanViewModel.swift` | Everything else: backend choice (daemon if enabled, else authorized helper), daemon registration and the AppleScript fallback, lease renewal, 1 s poll (`.common` run-loop mode), sample validation, control owner (§4), control pipeline (§4), write results and errors, sleep/wake, sensor watchdog, termination, history (30 s samples kept for 24 h, through `HistoryStore`), menu bar title, autostart (`SMAppService.mainApp`), activation policy. |
| `Views/Theme.swift` | Design tokens: spacing, radii, sensor/fan/owner colors, thermal scale, `.card()` (material, Liquid Glass on macOS 26 when built with Swift ≥ 6.2), `TemperatureText` (locale unit and format). |
| `Views/ContentView.swift` | Layout: owner pill + live temperatures → banners → auth card → fan cards (adaptive grid, or "no fans") → history chart → rules → Reset. Compact below 900 pt height. Settings in the toolbar. Holds `WindowAccessor` and `MainWindowDelegate`; closing the window hides it. |
| `Views/FanCard.swift` | One fan: speed ring gauge around the spinning fan, RPM, Auto/Manual picker, slider (50 RPM steps), presets. |
| `Views/SettingsView.swift` | Settings scene: General (login, accessory mode, menu bar label, version) and Fan response (tuning). |
| `Views/RulesEngineView.swift` | Rules list and the "Fan response" tuning sliders. |
| `Views/ControlStatusViews.swift` | Owner pill (with write progress and stale-data warning), error and notice banners, fanless state. |
| `Views/TempHistoryChartView.swift` | Swift Charts multi-series history with rolling window, hover inspection, min/max strip. |
| `Views/SpinningFanView.swift` | Core Animation fan (`CABasicAnimation` on `transform.rotation.z`), speed `2·ratio^0.55` rev/s, paused while the app is inactive. **Keep it Core Animation**: SwiftUI Canvas redraws were profiled as costly. |
| `Core/Control/FanMath.swift` | Pure percent ↔ RPM conversion, including the linked-fan mapping (unit-tested). |
| `Core/Control/ThresholdLatch.swift` | On/off state of threshold rules with hysteresis around the threshold (unit-tested). |
| `Core/Control/FanCommandCoalescer.swift` | Serial fan-write queue state: latest command per fan, `reset` drops pending sets (unit-tested). |
| `Core/Control/HelperProcess.swift` | Runs `smc-helper` with a time limit (`get` 3 s, `set` 45 s, `reset` 30 s; SIGTERM then SIGKILL), stdout and stderr kept apart (unit-tested). |
| `Core/Control/TemperatureFilter.swift` | Per-sensor sample validation: bounds, rises accepted at once, large falls after 3 consistent samples, a lost sensor expires after 10 missed samples (unit-tested). |
| `Core/Control/SensorWatchdog.swift` | Age of the last valid sample: stale after 5 s, release after 10 s (unit-tested). |
| `Core/Control/ControlOwner.swift` | `system` / `manual` / `rules`. |
| `Core/Control/ControlOwnership.swift` | Owner transitions (rules on/off, manual, reset, sensor loss, write failures) as pure state returning effects that `FanViewModel.perform` carries out (unit-tested). |
| `Core/Control/SMCValueDecoding.swift` | Pure decoding of SMC payloads (signed `sp**`, `flt`, `fpe2`, `ui*`) and the `FS!` bitmask; **also compiled into the helper** (unit-tested). |
| `Core/Localization.swift` | `L10n.text` / `L10n.format` for runtime-built strings. |
| `Localization/*.lproj` | en (dev), fr (verified), de/es/zh-Hans (unverified). |

**Security posture today:** the app and helper are signed with hardened runtime only. The app is
**not App-Sandboxed** (there's no entitlements file), and nothing runs in the kernel: there's no
kext, only the existing AppleSMC IOKit user client. The App Sandbox can't be enabled while the setuid
helper fallback exists; it follows once the Phase 3 daemon is verified and the helper removed (see `docs/ROADMAP.md` Amendment A.3,
KNOWN_ISSUES P2-10).

**Persisted UserDefaults keys:** `triggerRules`, `isRulesEngineEnabled`,
`maximumCommandRiseRatePercentPerSecond`, `maximumCommandFallRatePercentPerSecond`,
`coolingTemperatureHysteresis`, `minimumCommandChangePercent`, `coolingConfirmationSeconds`,
`tempHistory` (legacy: migrated to `history.json` and removed), `runInAccessoryMode`, `menuBarShows{FanSpeed,CPUTemp,GPUTemp,BatteryTemp}`,
`temperatureHistoryDisplayWindow`, `show{CPU,GPU,Battery,FanTarget}History`,
`triggerRulesUnreadableBackup` (written only when saved rules can't be decoded).
Renaming a key loses user data, so migrate it instead.

## 4. Domain knowledge

### SMC protocol
- Kernel struct `SMCKeyData_t`. It must match the kernel's 80-byte layout, so don't reorder fields.
  Selector `2` (`kernelIndex`). `data8` = `9` readKeyInfo, then `5` readBytes. Write is `6`.
  `output.result != 0` means the SMC rejected the request.
- Keys are 4-char codes (`FourCharCode(fromString:)` **preconditions length 4**, so fan ids ≥10
  would crash). Payloads are at most 32 bytes.
- **Reads work unprivileged. Writes need root**, which is why the setuid helper exists.

| Type | Encoding |
|---|---|
| `ui8 ` `ui16` `ui32` | big-endian unsigned |
| `flt ` | float32, **little-endian** (Apple Silicon fan and temp keys) |
| `fpe2` | unsigned 14.2 fixed point, big-endian (Intel RPM) |
| `sp78` etc. | signed fixed point, big-endian two's complement (`SMCValueDecoding`) |
| `{fds` | fan descriptor; name in bytes 4–15 |

| Key | Meaning |
|---|---|
| `FNum` | fan count (0 on fanless Macs) |
| `F{n}Ac` `F{n}Mn` `F{n}Mx` `F{n}Tg` | actual / min / max / target RPM |
| `F{n}Md` (Intel, some AS) / `F{n}md` (AS, probed via `F0md`) | mode: 0 auto, 1 forced; **3 is seen on AS and treated as auto** |
| `FS! ` | Intel forced-fan bitmask (bit n = fan n) |
| `Ftst` | Apple Silicon "fan test" unlock. Setting it to 1 makes `thermalmonitord` yield fan control. Needed on M1–M4. Per code comments, M5+ accepts a direct mode write (unverified). |
| CPU temps | `TC0P TC0D TC0F TC1C TCAD TCBD Tp09 Tp0T Tp01 Tp05 Tp0D Tp0C Tp0g Tp0h Te0S` (max of the valid ones) |
| GPU temps | `TG0D TG0H TG0P Tg05 Tg0j Tg0g Tg01 Tg0c` (first valid) |
| Battery temps | `TB0T TB1T TB2T Tw0P Ts0P Th0H` (first valid) |

### Control sequences
- **Intel, forced:** write `F{n}Md`=1 if the key exists, otherwise set the `FS!` bit. Then write
  `F{n}Tg` (fpe2 or flt). **Auto:** the reverse.
- **Apple Silicon, forced** (`unlockFanControl`): try a direct `mode=1` write. If that fails,
  write `Ftst=1` (up to 100×50 ms), **sleep 3 s**, then retry the mode write up to 300×100 ms.
  **Worst case is about 38 s inside a single helper call.** Then write `F{n}Tg` as flt.
- **Apple Silicon, auto (per fan):** mode=0, target=0. **This leaves `Ftst` as it was.**
  Only `reset` writes `Ftst=0` afterwards.
- Every percentage is per fan: `rpm = Mn + pct × (Mx − Mn)`.

### Rules → command pipeline (`RuleController`, run by `FanViewModel.evaluateRules` once per poll)
1. **Sample validation** (`TemperatureFilter`, one per sensor). Valid bounds: CPU/GPU 10–115 °C,
   battery 5–70 °C. A rise is accepted at once. A fall of more than 25 °C (battery: 8 °C) is
   accepted after 3 consistent samples. After 10 missing or invalid samples the sensor reads nil,
   so its rules stop contributing. The filters are reset on wake.
2. **Cooling hysteresis** (default 5 °C). Curve rules use a per-sensor held temperature: rises
   pass through at once; falls pass only once they're at least the hysteresis below the held
   value. Threshold rules use `ThresholdLatch` on the measured temperature: on at `T ≥ thr`, off
   only at `T ≤ thr − hysteresis`, so a sensor idling near the threshold doesn't toggle the rule.
3. Every enabled rule is evaluated and the **highest demand wins**. Threshold rule: latched →
   `pct`. Curve rule: linear `minSpeed…maxSpeed` across `minTemp…maxTemp`, 0 below `minTemp`.
4. **Deadband** (default 4%) plus a **cooling confirmation** (default 8 s): a lower target has to
   persist before it's accepted.
5. **Slew limiter**: rise 6 %/s, fall 3 %/s (adjustable 0.5–10). The very first evaluation after
   the engine starts, a release or a reset is applied at once, not ramped (confirmed on hardware).
   Polls without demand prime the limiter at 0%, so a demand that appears later ramps in at the
   rise rate unless it is ≥ 90%.
6. **Emergency bypass**: a demand ≥ 90% skips steps 4 and 5.
7. Apply through `applyRulePercentage` when the command moves ≥ 0.1%. When demand reaches 0 and
   the command ramps below 0.5%, `releaseFans()` (a `reset`) hands control back to macOS.
8. Every fan write (`setFanMode`, `releaseFans`) goes through `FanCommandCoalescer`: one helper call
   at a time on a serial queue, only the latest pending command per fan, a `reset` drops pending
   sets. Writes never trigger a status refresh themselves: a refresh re-runs `evaluateRules`,
   which during a ramp queues another sub-percent step, so they fed back into each other
   (387 writes/min were measured). Rules are evaluated once per one-second poll.
9. Every helper call goes through `HelperProcess.run` with a time limit, so a hung helper can't
   stop polling or hold up a queued `reset`.
10. **Write results.** A failure shows a banner (`fanCommandError`). A failed `set` queues a
    `reset`; a manual setting ends, and after 3 consecutive failed `set`s the rules engine is
    turned off. Only a successful `set` clears a `set` failure.

### Who controls the fans (`controlOwner`)
- `system`: nothing forced. `manual`: the user's mode, slider or preset (window or menu).
  `rules`: the rules engine is on; it forces fans only while a rule demands cooling.
- A manual action while rules are on turns the engine off ("Rules paused" notice) without a reset,
  then sends its own speeds. Turning rules on releases a manual setting first. Reset, or the last
  manual fan going back to Auto, sends `reset` and sets `system` (and turns rules off).
- `displayedOwner` shows `system` while the helper isn't authorized.
- The poll timer runs in `.common` mode, and a `ProcessInfo` activity (no App Nap) is held while
  the owner isn't `system`.
- **Sensor watchdog:** `pollTick` checks it every second even if `get` is hanging. 5 s without a
  valid sample shows "Sensor data stale"; 10 s while the owner isn't `system` releases the fans
  (manual ends; the rules engine stays on and resumes with fresh readings).
- **Sleep:** `willSleep` queues a `reset` and stops writes; `didWake` resets filters, controller
  state and watchdog, then on the first sample re-applies a manual setting or lets the rules run.
- **Launch and wake reconciliation:** on the first sample, fans reported forced while the app
  isn't forcing them (left by a crash or `kill -9`) are released once.

## 5. Safety invariants (must always hold — PRs are reviewed against these)

1. **Control returns to macOS** on: user reset, rules engine disabled or cleared, app quit,
   app crash or kill, helper failure, sustained sensor loss, and sleep. *(A crash or `kill -9`
   is only handled at the next launch unless the Phase 3 daemon is approved (unverified on hardware); release before sleep is
   unverified on hardware. See P0 in KNOWN_ISSUES.)*
2. **Heat responses are never delayed.** Smoothing applies only to cooling or acoustics. A rise
   must reach the controller within one poll.
3. **Thermal control keeps running** whatever the UI is doing: hidden, occluded, menu open,
   slider being dragged, App Nap. No main-run-loop default-mode-only timers for control.
4. **One writer.** Fan writes are serialized and ordered. A stale `set` must never land after a
   `reset`.
5. **Every write result is checked and surfaced.** No silent failures, and the UI always shows
   **who is in control**: macOS, Manual, or Rules.
6. **The helper's stdout is a protocol channel.** Only JSON or the status line goes there;
   diagnostics go to stderr. The app must not merge stderr into the JSON pipe.
7. **The privileged surface stays minimal.** Validate every argument in the helper, add no new
   privileged verbs without review, and never shell out from root code.
8. **Fanless Macs and missing sensors degrade gracefully.** Show the state; never spin forever.

## 6. Design direction ("beautiful")

Phase 5 replaced the original ad hoc UI (forced dark mode, ~12 raw font sizes, 7 accent
hues with overlapping meanings (purple means GPU *and* rules), and tiny text: 8–10 pt, shrunk to
about 6 pt by `minimumScaleFactor`). Keep new UI on the tokens in `Views/Theme.swift`. The UI defect list is the "UI" section of `docs/KNOWN_ISSUES.md`.
Target a **native, calm, instrument-panel** look:

- **Native first.** Follow the macOS HIG: system materials (`.regularMaterial`), semantic colors
  (`.primary`/`.secondary`), support both Light and Dark, and use the system accent for interactive
  controls.
- **Design tokens in one place.** Proposed: `Views/Theme.swift` with spacing 4/8/12/16/24, radii
  8/12/16, text styles (`.title2 .headline .body .callout .caption`) instead of point sizes, and
  `.monospacedDigit()` on every live number so values don't jitter.
- **Color carries meaning.** Use one consistent thermal scale (cool→hot) wherever temperature
  appears, one color per sensor shared by chart, legend, and menu, and keep the accent for actions.
- **Hierarchy:** (1) who controls the fans, and the state now; (2) per-fan control; (3) history;
  (4) rules. Advanced tuning (rates, hysteresis, deadband) belongs in a `Settings` scene.
- **Menu bar:** consider `.menuBarExtraStyle(.window)` for a rich popover with live mini gauges.
- **Modern SwiftUI (macOS 14):** `.contentTransition(.numericText())`, `ContentUnavailableView`
  for empty or unauthorized states, `chartXSelection`, a `Settings` scene with `SettingsLink`, and
  restrained `.symbolEffect`. **Liquid Glass** (`.glassEffect()`) only behind
  `if #available(macOS 26, *)`, falling back to `.regularMaterial`.
- **Motion:** honor Reduce Motion (stop the spin and show RPM), keep transitions ≤ 0.3 s, and no
  per-frame SwiftUI redraws.
- **Accessibility:** VoiceOver labels and values for the fan indicator, chart, and sliders; full
  keyboard navigation; text contrast ≥ 4.5:1.
- Validate visual changes with screenshots from the user's Mac, in both appearances and in the
  compact layout.

## 7. Conventions

- **Localization:** every new user-visible string goes into **all five** `Localizable.strings`
  with the key unchanged, and placeholders kept in the same order. Mark non-verified translations
  in the PR. SwiftUI literals localize automatically. Runtime strings go through `L10n`.
- macOS 14 floor. Mark new UI state `@MainActor`. Keep blocking work (Process, IOKit) off the
  main thread.
- Pure logic (the control pipeline, sample validation, percentage↔RPM) should move into
  Foundation-only types with no SwiftUI, AppKit, or IOKit imports, so it can be unit-tested
  (and compiled on Linux).
- No third-party dependencies without discussion.
- Keep the docs honest: README, `CHANGELOG.md`, `SECURITY.md` and `docs/KNOWN_ISSUES.md` must match
  the code.

## 8. Hardware test checklist (for any control, SMC, or helper change)

Run on a real Mac and report the model and chip. Use `tools/thermal-load` for repeatable load.
1. Manual: set each fan, check that the actual RPM follows within its min/max. Then Reset → macOS
   auto resumes, which you can see by RPM dropping to the idle curve.
2. Rules: CPU load raises the command promptly, cooling ramps down gently, and the rules clear back
   to Auto.
3. Quit, `kill` (SIGTERM), and Ctrl-C while fans are forced → fans return to auto. Force-quit
   and `kill -9` → fans stay forced until the next launch releases them *(Phase 3 fixes this)*.
4. Sleep and wake with rules active; hold the menu-bar menu open for 30 s under load; hide the
   window for 5 min. Control must keep working.
5. Linked fans on a two-fan Mac; any fanless Mac (MacBook Air) should show a graceful state.
6. Intel Mac, if one is available (the `FS!` and fpe2 paths).
