# Roadmap: make Fan Control safe, reliable, and beautiful

**Status:** Phases 0–5 merged (PRs #2–#8). Deviations from the plan: the bundle id stays
`com.pair.FanControl` (user's choice); the Team ID is a `TEAM_ID` build setting; the setuid helper
stays as a fallback until the daemon is verified on hardware, so the App Sandbox (A.3) waits; no
mockup was published before the redesign (user's choice). Owner transitions moved into the tested
`ControlOwnership`; the full split into `@Observable` models was not done. Hardware verification
waits until the end (user's choice). Phase 6 docs are done (README, CHANGELOG, SECURITY,
release notes); the tag, notarized DMG and GitHub release wait for the hardware run.

## Context
A full code review (now in `CLAUDE.md` and `docs/KNOWN_ISSUES.md`, merged in PR #1) found 6 P0
safety defects, 15 P1 bugs, and 9 P2 architecture, performance, and security issues. The P0s:
- Fans aren't returned to macOS on quit, crash, or sleep.
- A temperature reading can freeze.
- Polling stops while a menu is open.
- Fan writes run concurrently and out of order.
- There's no helper timeout and no handling of sensor loss.

The user wants near-zero bugs and a beautiful native UI. They have an **Apple Developer ID**, will
**attach their Mac (Apple Silicon M1–M3)** to this session through Remote Control, and want a plan
concrete enough that a lower-effort session can carry it out phase by phase.

Outcome: a notarized app where a privileged **SMAppService daemon** owns the SMC with a watchdog
lease, pure control logic is unit-tested, every safety invariant in `CLAUDE.md` §5 holds, and the UI
is redesigned to native macOS standards.

---

## How to run this plan (answer to "lower effort or Sonnet sub-agents?")

**Recommendation: this main session does the work in order, one phase per PR, at reduced effort.
Sonnet sub-agents only take isolated leaf tasks.**
- Most of the work lands in the same few files (`FanViewModel.swift`, `SMC.swift`, `Helper/main.swift`)
  and the phases depend on each other. Parallel agents would conflict, and each one starts cold and
  has to re-read everything.
- Effort per phase: **low** for 0, 4, and 6; **medium** for 1, 2, 3, and 5. Concurrency, XPC, and
  the control law are where subtle bugs hide.
- Good Sonnet sub-agent tasks, given a precise brief and file list:
  - translating new strings into de/es/zh-Hans/fr;
  - restyling one view file at a time against `Theme.swift` (Phase 5);
  - the CI YAML;
  - README and CHANGELOG prose.

  Never hand them the control logic, the SMC, the helper, or the daemon.

## Standing procedure for every phase (follow literally)
1. `git fetch origin main && git checkout -B jpagan26/beautiful-goldberg-c7763p origin/main`.
   Restart the branch from main after each merge.
2. Re-read `CLAUDE.md` §5 and the `docs/KNOWN_ISSUES.md` items in this phase's scope. Touch nothing
   outside that scope.
3. Write the code here. To verify, pull the branch on the attached Mac and run there
   (Bash with `_host` = the Mac):
   `swift test` (from Phase 0 on), then `ARCHS=arm64 SIGNING_IDENTITY=- ./build.sh`.
   Run the phase's hardware checks. Report the Mac model and chip.
4. Delete fixed items from `KNOWN_ISSUES.md`, keep the CLAUDE.md tables current, and add every new
   user-visible string to **all 5** `Localizable.strings` files.
5. Commit, push, open a draft PR (summary plus a hardware test table), subscribe to PR activity,
   and stop for the user's review before the next phase.
6. **If a hardware result contradicts a hypothesis, stop and report.** Don't improvise SMC
   sequences.
7. Each phase starts with a Mac-attach check: if the Mac isn't attached, call
   `list_computer_folders` and then `request_computer_folder`.

---

## Phase 0: tooling and safety net (low)
- **Mac setup:** confirm `xcode-select -p`, `swift --version`, and that the repo is cloned on the Mac.
- **`Package.swift`** (for tests only; the app still builds with `build.sh`): library target
  `FanCore` at path `Core/Control` (Foundation only), test target `FanCoreTests` at
  `Tests/FanCoreTests`. Add `Core/Control/*.swift` to `APP_SOURCES` in `build.sh`; Phase 2's helper
  changes don't need it.
- **`build.sh`:** default `SIGNING_IDENTITY` to `-`, so the real identity comes only from the
  environment. Read the version from a new `VERSION` file, used for the Info.plist values and the DMG
  name. `ContentView` shows `Bundle.main.infoDictionary["CFBundleShortVersionString"]` instead of the
  hard-coded "v2.0".
- **`.github/workflows/ci.yml`:** a `macos-15` runner with jobs `swift test` and
  `ARCHS=arm64 SIGNING_IDENTITY=- ./build.sh`.
- Fix P1-13: add the "Run in accessory mode" key to the en, fr, de, and zh-Hans files.
- **Done when:** CI is green on the PR, and the app builds and launches on the Mac.

## Phase 1: extract pure control logic and tests (medium) — fixes P0-2
Create these Foundation-only files under `Core/Control/` (no SwiftUI, AppKit, or IOKit), moving
logic out of `ViewModels/FanViewModel.swift`:
- `SensorType.swift`: move `TriggerRule.SensorType` here as `SensorKind`, keeping
  `typealias TriggerRule.SensorType = SensorKind` so the persisted `triggerRules` JSON keeps
  decoding. Move `TriggerRule` into `Core/Control/` too, because the evaluator needs it, and remove
  it from `Models/FanJSON.swift`.
- *(Done early, in Phase 2, because wake handling needs it.)* `TemperatureFilter.swift`: replaces
  `acceptTemperature` and `cleanHistoricalTemperature`. Same
  bounds (CPU/GPU 10–115, battery 5–70) and max step (25 / 8). **New:** a candidate outside the max
  step becomes `pending`. If **3 consecutive** candidates fall within max step of each other, the new
  level is accepted (P0-2). `reset()` exists for wake.
- `RuleEvaluator.swift`: `static func demand(rules:temps:) -> Double?`, the highest-wins logic for
  threshold and curve rules, taken from `evaluateRules`.
- `ResponseShaper.swift`: a struct holding the hysteresis (`temperatureForFanControl`), the deadband
  plus cooling confirmation (`deadbandedRuleTarget`), the slew limiter (`filteredRuleTarget`), and
  the emergency bypass at 90%. API: `mutating func step(desired: Double, now: Date) -> Double`, plus
  `reset()`. The constants come from a `ResponseSettings` struct.
- `FanMath.swift`: `rpm(forPercent:fan)`, `percent(forRPM:fan)`, and `highestTargetPercent(fans)`.
  Move `FanJSON` here too, so both the app and `FanCore` see it.
- `FanViewModel` becomes a thin caller of these types. **UserDefaults keys and behaviour are
  unchanged, except for P0-2.**
- **Tests** (`Tests/FanCoreTests/`): one test for each behaviour listed in
  `docs/FORK_CHANGELOG.md` "Automatic fan-control behaviour":
  - rise rate, fall rate, bypass at ≥90%, hysteresis, deadband;
  - cooling confirmation, and its restart when demand rises again;
  - curve interpolation, and highest rule wins;
  - a regression test for P0-2 (40 °C, then a sustained 75 °C: accepted on the 3rd sample).
- **Done when:** `swift test` passes on the Mac and in CI, and the manual smoke test (checklist item
  2) behaves as before.

## Phase 2: P0 safety in the current setuid architecture (medium)
These are quick, important fixes that ship before the daemon. The pieces Phase 3 reuses are marked ⟳.

**Implementation notes (2026-12-08).** Items 1–8 are written; item 8's P1-4 experiment and item 9
need the user's Mac. Differences from the plan below:
- Item 1 became `Core/Control/HelperProcess.swift` plus `FanCommandCoalescer` (done during Phase 0)
  instead of a `HelperClient` facade; results are surfaced through `fanCommandError`.
- Item 3: manual actions turn the rules engine off with a notice; Reset also turns it off.
- Item 4: quitting doesn't block the main thread; it returns `.terminateLater`, queues `reset`
  through the coalescer (so it can't race an in-flight `set`), and replies when the queue is empty
  or after 20 s. Fans found forced on the first sample after launch are released (crash recovery).
- Item 6 adds a per-sensor expiry in `TemperatureFilter` (10 missed samples), so a rule never acts
  on a frozen reading of one lost sensor.
- Item 8: P2-8 was already fixed. P1-4 is mitigated without the experiment: the app sends `reset`
  (which writes `Ftst=0`) when the last manual fan returns to Auto.
1. ⟳ **`ViewModels/HelperClient.swift`** (new, `@MainActor` facade with a serial background queue):
   - `run(args, timeout) async -> HelperResult {exitCode, stdout, stderr}`, with **separate**
     stdout and stderr pipes, reading both before `waitUntilExit`. On timeout: `terminate()`, then
     `kill(pid, SIGKILL)` after 1 s. Timeouts: `get` 3 s, `set` 45 s (the Apple Silicon unlock can
     take about 38 s), `reset` 15 s.
   - **Command coalescing:** keep the latest desired command per fan. Only one write is in flight
     at a time. `reset` clears the pending sets and bumps a generation counter, so a stale result
     is dropped.
   - This fixes P1-1: every failure is published as `lastError`, and the UI shows it in a banner.
     (Already done in Phase 0: P1-7, `get` no longer merges stderr into the JSON pipe; P0-4,
     writes go through the serial, coalescing `FanCommandCoalescer`; the P0-5 hang, every call
     goes through `Core/Control/HelperProcess.run` with these time limits, `reset` at 30 s.
     `HelperClient` wraps those pieces and adds the published error state.)
2. **Polling (P0-3):** add the timer with `RunLoop.main.add(timer, forMode: .common)`. While
   control is owned by Manual or Rules, hold
   `ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason:)`,
   and end it when control returns to the system.
3. **Ownership model (P1-8, invariant 5):** `enum ControlOwner { case system, manual, rules }`,
   published.
   - Any manual action (slider, preset, menu preset, mode picker) while Rules is active sets
     `isRulesEngineEnabled = false` and shows the notice "Rules paused — manual control".
   - Turning on Rules takes ownership.
   - Reset or Auto returns ownership to `.system`.
   - A status pill shows the owner in the window header and in the menu bar menu.
4. **Termination (P0-1, partial):** add an `AppDelegate` via `@NSApplicationDelegateAdaptor`.
   - `applicationShouldTerminate`: if the owner isn't `.system`, run the helper `reset`
     synchronously (5 s timeout), then return `.terminateNow`. If the reset fails, still terminate
     and log it.
   - Install a `DispatchSource.makeSignalSource` for SIGTERM and SIGINT that does the same.
   - Crashes and `kill -9` are covered by Phase 3.
5. **Sleep and wake (P0-6):** on `NSWorkspace.willSleepNotification`, if the owner isn't `.system`,
   reset to Auto and remember the owner. On `didWakeNotification`, call `TemperatureFilter.reset()`
   and `ResponseShaper.reset()`, clear `lastSetSpeedPercent`, and give control back to the
   remembered owner on the next valid sample.
6. **Stale data and sensor loss (P0-5):** track `lastValidSampleAt`. After 5 s without a valid
   sample, the UI shows "Sensor data stale". After **10 s** while the owner isn't `.system`, reset to
   Auto, set the owner to `.system`, and show a banner.
7. **UX fixes:**
   - P1-2: switching a fan to Manual starts at its current target (or actual) RPM, not at minimum.
   - P1-10: the mode picker maps through `FanMode(rawValue:)?.isAutomatic`.
   - P1-9: use `WindowGroup(id: "main")` and `@Environment(\.openWindow)`.
   - P1-14: show autostart errors.
   - P1-15: compact padding in the rules view.
8. **SMC and helper:**
   - P1-5 and P1-6: add `getValue(_:allowZero:)`, used for `F{n}Ac`, `F{n}Tg`, `F{n}Mn`, and `FNum`.
     When `FNum` is missing or 0, the helper emits `{"fans":[],…temps}`. The UI gets a
     **"This Mac has no fans"** state that still shows temperatures and hides fan and rules controls.
   - P1-11: generic `FS!` bitmask.
   - P1-12: signed decoding of the `sp**` types.
   - P2-8: use `kIOMainPortDefault`.
   - P1-4: **hardware experiment first, on the M1–M3.**
     1. Force fan 0, then set it to Auto with `smc-helper set 0 0`.
     2. Read `Ftst`, `F0md`, and `F0Ac` for 60 s under idle and under `tools/thermal-load`.
     3. If RPM doesn't follow the macOS curve while `Ftst=1`, add: once every fan is auto,
        write `Ftst=0`.

     Record the result in CLAUDE.md §4.
9. **Hardware checks:** checklist items 1–5 in CLAUDE.md §8 (item 3 only for quit and SIGTERM),
   plus holding the menu open for 30 s under thermal-load to confirm the rules keep reacting.

## Phase 3: privileged daemon (SMAppService) + XPC + watchdog (medium) — fixes P0-1 fully, P2-1, P2-2, P2-7
- **3.0 Spike (go/no-go):**
  - Build a minimal daemon `fancontrold` and register it with
    `SMAppService.daemon(plistName: "<bundleid>.daemon.plist")`. It needs the Developer ID signature
    and hardened runtime, and the user approves it in System Settings ▸ Login Items.
  - Add one XPC method that returns `FNum`.
  - If registration or XPC fails, **stop and report**; Phase 2 already makes the app safe without
    the daemon.
- **Bundle id:** new id `io.github.jptorres26.FanControl` (confirm with the user at the start of
  the phase). Daemon label: `io.github.jptorres26.FanControl.daemon`. On first launch, migrate
  UserDefaults by copying every key in CLAUDE.md §3 from the `com.pair.FanControl` suite.
- **Layout:**
  - `Daemon/main.swift`, `Daemon/XPCService.swift`, `Shared/FanControlXPCProtocol.swift`.
  - Plist at `Contents/Library/LaunchDaemons/<label>.plist`: `BundleProgram` =
    `Contents/MacOS/fancontrold`, `MachServices` = { label: true }, `AssociatedBundleIdentifiers`.
  - Build it in `build.sh` from `Core/SMC.swift`, `Core/Control/FanMath.swift`, `Shared/*`, and
    `Daemon/*`.
- **Protocol** (`@objc`, all with reply blocks): `status() -> Data` (the SystemStatusJSON bytes),
  `setFan(id, mode, rpm) -> (Bool, String?)`, `resetAll() -> (Bool, String?)`, `renewLease(seconds)`.
- **Daemon:**
  - One long-lived SMC connection and a serial queue for all SMC access. Validate arguments as the
    helper does today.
  - Check the caller with `connection.setCodeSigningRequirement("anchor apple generic and identifier \"<app bundle id>\" and certificate leaf[subject.OU] = \"<TEAMID>\"")`.
  - **Watchdog:** while any fan is forced, require a lease renewal at least every 3 s, granting at
    most 5 s. When the lease expires or the client disconnects, call `resetFanControl()`. On daemon
    start, also call `resetFanControl()`, so a crash or reboot always leaves the fans on Auto.
- **App:**
  - `HelperClient` becomes a protocol with an `XPCHelperClient` implementation. The app renews the
    lease on every poll while the owner isn't `.system`.
  - Onboarding replaces the AppleScript authorization card:
    `register()` → if `.requiresApproval`, show the steps and call
    `SMAppService.openSystemSettingsLoginItems()`.
  - **Remove** `Helper/`, the setuid authorization code, and `checkAuthorization`.
- **Release pipeline in `build.sh`:**
  - Sign every Mach-O, inside out, with `--options runtime --timestamp`.
  - `xcrun notarytool submit … --keychain-profile "$NOTARY_PROFILE" --wait`, then `xcrun stapler
    staple` on the app and the DMG. Skip both when `SIGNING_IDENTITY=-`.
  - Generate an `.icns` with `iconutil`.
- **Hardware checks:** the full checklist, including **`kill -9` of the app → fans on Auto within
  5 s**, and a reboot while fans are forced → Auto after login.

## Phase 4: performance and structure (low)
- **P2-3:** a `HistoryStore` that writes `~/Library/Application Support/<bundleid>/history.json`
  atomically every 30 s. It migrates the `tempHistory` UserDefaults key once and then removes it.
- **P2-4:**
  - The chart gets a history snapshot published only on change (every 30 s), with live values
    passed separately.
  - The `DateFormatter` becomes a `static let`.
  - Check on the Mac: Activity Monitor CPU at idle with the window visible, measured before and after.
- **P2-5:** split `FanViewModel` into `@MainActor` `ThermalController` (owner, rules, shaping),
  `HistoryStore`, and `AppSettings` (UserDefaults-backed). The views get them as environment
  objects.

## Phase 5: design overhaul (medium; leaf view tasks can go to Sonnet)
1. **5.0 Mock first:**
   - Build an HTML or SwiftUI-preview mock of the main window and the menu bar popover, in Light and
     Dark, and publish it as an artifact (call `guide(intent: "design")` first).
   - Get the user's approval before writing SwiftUI.
2. **`Views/Theme.swift`:**
   - Spacing 4/8/12/16/24 and radii 8/12/16.
   - Text styles instead of point sizes; `.monospacedDigit()` on every live number.
   - A `ThermalColor.forTemperature(_:)` scale, and sensor colors defined once.
   - Drop `.preferredColorScheme(.dark)`, use semantic colors and `.regularMaterial`, and support
     Light and Dark.
3. **Main window, top to bottom:**
   1. Header with the owner pill and the state.
   2. Fan cards, each with the Core Animation fan inside an RPM ring gauge colored by thermal state.
   3. History chart, restyled.
   4. Rules as cards, each with a mini curve preview.
4. **`Settings` scene:** fan response tuning, menu bar contents, start at login, and accessory mode,
   moved out of the main window.
5. **Menu bar:** `.menuBarExtraStyle(.window)` popover with the owner pill, a mini gauge per fan,
   temperatures, presets, Open, and Quit.
6. **Accessibility:**
   - Under Reduce Motion, the fan view stops spinning (`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`).
   - VoiceOver labels and values for the fan view, the chart summary, and the sliders.
   - Keyboard focus order.
   - Contrast of at least 4.5:1.
7. **Check:** `screencapture` from the Mac in Light, Dark, and compact (<900 pt) layouts, attached to
   the PR. Remove `TempMetricCard.swift`.

## Phase 6: release polish (low)
- Rewrite the README to match reality: install, daemon approval, safety behaviour.
- Add a root `CHANGELOG.md` with a 3.0.0 entry. *(Done; `docs/FORK_CHANGELOG.md` stays as the upstream handoff record, unchanged.)*
- Replace both SECURITY.md templates with a real policy covering the daemon threat model.
- Have Sonnet translate the new strings, and mark them unverified.
- Tag `v3.0.0`, build and notarize the DMG, and draft a GitHub release with notes.

---

## Amendment A (2026-12-08): UI bugs, modernization, sandboxing
The user asked for a UI bug review, a modernization pass, and proper sandboxing. They chose
**macOS 14 Sonoma as the new minimum**.

### A.0 Do now (docs and config only, added to the open Phase 0 PR #2)
- **Raise the floor to 14.0** in three places: `build.sh` (`MACOS_DEPLOYMENT_TARGET` default),
  `Package.swift` (`.macOS(.v14)`), and CLAUDE.md (§1 rule 2, §2 table, §7: "macOS 14 floor;
  `@Observable` allowed; two-parameter `onChange`"). No code needs to change for this.
- Add the **UI-x** findings below to `docs/KNOWN_ISSUES.md` as a new "UI" section.
- Add **P2-10 Not sandboxed** to `docs/KNOWN_ISSUES.md`.
- **Correct CLAUDE.md §6.** The gray text measures about 5.6:1 contrast, which passes. The real
  problem is size: 8–10 pt text shrunk to about 6 pt by `minimumScaleFactor`.
- Fold the tasks below into the matching phases of ROADMAP. Update the PR description.

### A.1 UI bugs found in the code review (KNOWN_ISSUES "UI" section; target phase in brackets)
| # | Location | Bug |
|---|---|---|
| UI-1 | `Views/FanControlRow.swift`, menu presets in `App/FanControlApp.swift` | Fan controls stay enabled while the helper isn't authorized, so writes fail silently. Disable them and point to authorization. [P2] |
| UI-2 | `FanControlRow` mode picker | A click isn't reflected until the next successful poll, which can take up to about 38 s during an Apple Silicon unlock. There's no pending state, so repeated clicks spawn more helpers. Add pending and progress state through `HelperClient`. [P2] |
| UI-3 | `FanControlRow` slider | On switching to Manual, the slider starts from the Auto target (0 on Apple Silicon), so the label shows a negative percentage until the next poll. Fix along with P1-2. [P2] |
| UI-4 | `App/FanControlApp.swift` menu bar label | The text width changes every second because digits aren't monospaced, which shifts the other menu bar items. [P5; trivial, can go in P2] |
| UI-5 | `TempHistoryChartView.swift:354,449-450,490` | `String(format:)` ignores the locale: fr/de/es get "." instead of ",". Celsius only, no °F. Use `MeasurementFormatter` (it converts to the user's preferred unit), store °C. [P5] |
| UI-6 | `TempHistoryChartView.swift:338` | The x-axis forces a 24-hour clock, and the 24 h window shows no dates. [P5] |
| UI-7 | Chart line marks | Lines connect across gaps (app closed, sleep), drawing straight lines across hours. Break the series on any gap longer than 90 s. [P5] |
| UI-8 | `TempHistoryChartView.swift:285` | The caption says "blue fan target", but the line is cyan and solid; FORK_CHANGELOG says dashed. [P5] |
| UI-9 | `SpinningFanView.swift:134,161` | Blade and hub geometry use fixed point offsets tuned for 80 pt, but the view is drawn at 88 and 140 pt, so it doesn't scale *(hypothesis: confirm with a screenshot)*. Scale the geometry by radius. [P5] |
| UI-10 | `SpinningFanView` | The animation pauses whenever the app is inactive, so a visible but unfocused window shows a stopped fan while RPM changes. Pause on window occlusion instead. [P5] |
| UI-11 | `App/FanControlApp.swift` `onAppear` | Accessory mode is applied after the window appears, so the Dock icon flashes at launch. Apply it in `AppDelegate.applicationWillFinishLaunching`. [P2, with the AppDelegate] |
| UI-12 | `Views/ContentView.swift` | The authorization prompt sits below the history chart, so on first launch it's below the fold. [P5] |
| UI-13 | `ContentView` header with `HiddenTitleBarWindowStyle` | The compact header may overlap the traffic-light buttons *(hypothesis: screenshot)*. [P5] |
| UI-14 | All views | No accessibility labels; plain-style preset buttons have no focus ring; text is effectively about 6 pt. [P5] |
| UI-15 | `FanViewModel.rules` `didSet` | Every tick of a rule slider re-encodes all rules and writes them to UserDefaults. Debounce the save. [P4] |

P1-1 (errors only shown inside the authorization card) and P1-14 (the autostart toggle flipping
back silently) already cover two more UI symptoms.

### A.2 Modernization (macOS 14 floor) — Phases 4 and 5
- **Phase 4:** `@Observable` models replace `ObservableObject` as part of the `FanViewModel` split;
  use the two-parameter `onChange`.
- **Phase 5:**
  - `.contentTransition(.numericText())` and `.monospacedDigit()` on every live value.
  - `ContentUnavailableView` for the fanless, no-data, unauthorized, and daemon-not-approved states.
  - Charts: `chartXSelection` replaces the custom hover overlay; `chartScrollableAxes` for the
    24 h view.
  - A `Settings` scene with `SettingsLink`.
  - `MenuBarExtra` with `.window` style.
  - Restrained `.symbolEffect` on status icons.
  - **Liquid Glass:** `if #available(macOS 26, *) { .glassEffect() }` on cards and the popover,
    falling back to `.regularMaterial`.
  - Keep the Core Animation fan, and add Reduce Motion support.

### A.3 Sandboxing (P2-10) — part of Phase 3
**Current state:**
- No entitlements file. The app and helper are signed only with `--options runtime` (hardened
  runtime), so **the app isn't App-Sandboxed**.
- Nothing runs in the kernel: there's no kext, only the AppleSMC IOKit user client that already
  exists.

**Why not enable it now:** the App Sandbox would break the current design. It blocks:
- opening AppleSMC through IOKit from the app;
- running the setuid helper, because child processes inherit the sandbox;
- the AppleScript administrator authorization.

So sandboxing comes with the daemon:
- **App:**
  - Entitlements `com.apple.security.app-sandbox` = true, with **no** network or file entitlements.
  - `com.apple.security.application-groups` = [`<TEAMID>.io.github.jptorres26.FanControl`].
  - The daemon's `MachServices` name is prefixed with that group, so the sandboxed app may look
    it up. *(Verify in the 3.0 spike. Fallback: `temporary-exception.mach-lookup.global-name`.)*
  - The app no longer links IOKit or `Core/SMC.swift`; every SMC access goes through XPC.
- **Daemon:**
  - Runs as root with hardened runtime, not App-Sandboxed, because it needs IOKit writes.
  - Its surface stays minimal: XPC only, a client code-signing requirement, argument validation,
    and no shell or file writes.
- **Containers:** once sandboxed, the app's preferences and Application Support live in
  `~/Library/Containers/<id>/`. Together with the bundle-id change, migrate from
  `com.pair.FanControl`, via `container-migration.plist` or a one-time import. Pick the mechanism
  in the spike.
- **Checks:**
  - CI asserts that `codesign -d --entitlements - "Fan Control.app"` contains `app-sandbox` true,
    and that both binaries carry the hardened runtime flag.
  - Hardware: during a full manual, rules, and reset session,
    `log show --last 5m --predicate 'sender == "Sandbox"'` shows no denials for the app. Login
    item and sleep/wake behaviour still work.

## Critical files
`ViewModels/FanViewModel.swift`, `Core/SMC.swift`, `Helper/main.swift` (removed in Phase 3),
`App/FanControlApp.swift`, `build.sh`, `Models/FanJSON.swift`, all of `Views/*`,
`Localization/*/Localizable.strings`.

New files: `Core/Control/*`, `Tests/FanCoreTests/*`, `Package.swift`, `ViewModels/HelperClient.swift`,
`Daemon/*`, `Shared/*`, `Views/Theme.swift`, `.github/workflows/ci.yml`, `VERSION`.

## Verification (each phase)
`swift test` and CI green; the app builds and launches on the attached M1–M3; the phase's
hardware checks from CLAUDE.md §8 are reported with the chip; KNOWN_ISSUES is updated; the
draft PR is reviewed by the user before the next phase.
