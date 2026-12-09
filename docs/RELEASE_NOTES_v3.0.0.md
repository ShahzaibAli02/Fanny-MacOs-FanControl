# Fan Control 3.0.0

Draft for the GitHub release. Publish only after the hardware checks below pass.

## Highlights
- **Safer by design.** A privileged background service now owns the fans. If the app quits,
  crashes or is force-quit, the fans go back to macOS automatic control within about 5 seconds,
  and after a reboot they always start on Auto.
- **Always clear who is in control:** macOS, Manual or Rules.
- **New native look:** Light and Dark mode, fan cards with live gauges, rule previews, a Settings
  window and a richer menu bar panel.
- **Calmer automatic control** that never delays a response to heat.

## Install
1. Open the DMG and drag Fan Control to Applications.
2. Open it and click **Authorize & Enable Fan Adjustments**.
3. Allow Fan Control in **System Settings › General › Login Items**.

Requires macOS 14 or later, on Apple Silicon or Intel.

## Upgrading from 2.x
Rules, settings and history are kept (history moves to a file in Application Support on first
launch). The old setuid helper is still used if you don't approve the service.

Full list: [CHANGELOG.md](../CHANGELOG.md).

## Before publishing (maintainer checklist)
- [ ] Bump `VERSION` to `3.0.0`.
- [ ] Build with `TEAM_ID`, a Developer ID `SIGNING_IDENTITY` and `NOTARY_PROFILE`.
- [ ] CLAUDE.md §8 hardware checklist on an Apple Silicon Mac, including `kill -9` → Auto within
      5 s and a reboot while forced.
- [ ] New screenshots in Light, Dark and compact layouts; replace the ones in the README.
- [ ] Tag `v3.0.0` and attach the notarized DMG.
