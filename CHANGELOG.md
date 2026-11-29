# Changelog

## 0.5.7

sensitivity now updates from akacross's own server. It behaves as before.

- **Updates and repairs come from updates.akacross.com** instead of GitLab, which kept refusing players with rate limits. If that server is down, the same files come from this GitHub repository.
- **Built on shared runtime 1.4.0**, which brings that fallback to every akacross mod.
- **Manifest.** Every file is pinned to v0.5.7 and the runtime files to runtime v1.4.0, with hashes, so a modified or missing file is repaired from the release.

## 0.5.6

Built on shared runtime 1.3.0. sensitivity behaves as before.

- **Interface code on the Dear ImGui 1.93.1 API.** `/sens` runs on whichever mimgui build you picked (1.72 by default) through the runtime's compatibility layer.
- **Shared runtime 1.3.0.** Updates and downloads go through the runtime's built-in HTTPS client.
- **Manifest.** Every file is pinned to v0.5.6 and the runtime files to runtime v1.3.0, with hashes, so a modified or missing file is repaired from the release.

## 0.5.3

Shared-runtime catch-up: sensitivity stays out of the way of open.mp launcher 1.7's in-game server browser too.

- **Hidden while open.mp's in-game server browser (F9) is open, with open.mp launcher 1.7 too.** The launcher's updated client was not recognised, so sensitivity drew over the browser again. Without open.mp nothing changes.

## 0.5.2

Shared-runtime catch-up: sensitivity stays out of the way of open.mp's in-game server browser.

- **Hidden while open.mp's in-game server browser (F9) is open**, so nothing draws over it; it comes back when the browser closes. Without open.mp nothing changes.

## 0.5.1

Shared-runtime catch-up: safer repairs, settings that save themselves, and updates offered instead of installed.

- A missing or damaged file is repaired from this version's own copy, never a newer one.
- Settings save themselves two seconds after you stop changing them, and when the game closes.
- **Updates are offered, never installed on their own**: Interface tab > Updates shows what an update would download, and `/sens update` installs it. Checking at startup is off by default.
- Menus and on-screen panels redraw only when something changes or you use them, which leaves more frames for the game; `/perf` shows what every akacross mod costs per frame.
- A key you have just bound no longer fires on the same press that bound it.
- Closing the game no longer releases graphics objects into a device that is shutting down (a crash on exit).

## 0.5.0

One main sensitivity with multipliers on top, and real cm/360.

- **One main sensitivity** (1.00 = the game's own speed at the Options slider) with multipliers on top: vehicle = main x Vehicle, aiming = main x ADS x the held gun. Every multiplier defaults to 1.00; Vehicle is new.
- **Per weapon is one multiplier per gun** (13 guns in five classes) with a "To class" button.
- Sliders keep a fixed range (main 0.01-2.00, multipliers 0.10-2.00); the box beside each keeps typed values to 0.001 and accepts values past the track. Scroll is 0.01, Shift 0.001; each row has Reset.
- **DPI drives cm/360 and in/360**, eDPI and a CS2 equivalent, from the camera math in gta_sa.exe. Changing DPI offers to rescale main to keep the same cm/360. `/sens measure` measures your real cm/360 over a full turn.
- Holding RMB in a vehicle no longer counts as aiming. Adjust keys: 1 main, 2 ADS, 3 vehicle, 4 held gun.
- 0.4.x settings are converted so every speed stays the same, and the old files are left in place for downgrades.
- **A log file and a `/sens log` command.** Everything the mod reports now also goes to `moonloader/logs/akacross.log` (one file shared by every akacross mod, rotated at 1 MB). `/sens log` shows what reaches chat and where the file is; `/sens log <off|error|warn|info|debug|trace>` changes it. moonloader.log keeps only warnings and errors.
- **Toasts from different mods share one stack** instead of drawing over each other, with redesigned cards (a repeated message shows a count instead of stacking copies). Toasts no longer leak ImGui windows over a long session.

## 0.4.1

**Shared runtime**

- Catches up with the current `akacross` runtime. This mod's own behaviour is
  unchanged.
- When a mod that ships the shared overlay host is installed (autobind, hud,
  fastmap, driving, vstorage or wanted), this menu and other mods' menus
  stack in a consistent order, and clicking either one brings it to the
  front. Without one, the menu draws exactly as before.
- The settings file is read and written through `akacross.carbJsonConfig`.
  Settings saved by earlier versions still load.
- Ships the versioned mimgui bundle (`lib/akacross/mimgui/`), with 1.72 as
  the default binding.

## 0.4.0

First public release. Earlier 0.1.x - 0.3.x versions shipped only as `sens.lua`
in the author's working tree and were never published.

**Look speed**

- Two independent multipliers: Normal (camera while not aiming) and Aiming
  (camera while ADS / RMB). `1.00` is the game's own speed. Aiming is not
  multiplied by Normal, so `0.50` is half speed while aimed.
- Optional per-gun Aiming overrides for six weapon groups: sniper, Deagle,
  shotgun, AK/M4, SMG and sawed-off. A ticked row replaces Aiming for that gun
  only.
- Scaling is applied to the current frame's mouse delta through
  `akacross.pad.scaleMouseDelta`. The options-menu mouse-acceleration pair is
  never written, so a changed value cannot leak into `gta_sa.set`.
- eDPI readout, presets, and a configurable nudge step.

**Config**

- Settings live in `config/sens/`. The namespace stays `sens` so an install
  upgrading from the older `sens.lua` filename keeps every setting and keybind.
- Schema 4. Schema 2 stored CS2-style ratios (felt ADS = Normal x Zoom);
  schema 3 converted those back to the speed actually felt, and schema 4 drops
  the separate track-width field. Older files are migrated on load; schema 1
  and unversioned files were already absolute and are read as-is.

**Menu**

- Settings window on `F6`, with Look, Per gun, Keybinds, Interface and About
  tabs. `F7` releases the cursor for live look testing while the window stays
  open.
- The slider track windows around the current value and stays anchored for the
  whole drag, so a held drag does not run toward a clamp. Hover and scroll to
  nudge; hold Shift for finer steps.
- Hold `1` or `2` plus Left/Right to adjust Normal or Aiming without opening
  the window; `3` through `8` do the same for the six weapon groups.
- Opening SA-MP chat with `T` keeps the menu interactive, including during F7
  test-look. Gameplay adjustment keys and keybind capture stay blocked while
  typing.
- UI scale is staged behind Apply because committing it rebuilds the font
  atlas; the rebuild runs before the next ImGui frame so glyphs and widgets
  grow together.

**Commands**

- `/sens`, `/sens on`, `/sens off`, `/sens status`, `/sens look`, `/sens copy`
  and `/sens help`.

**Packaging**

- The archive is drop-in: it vendors mimgui, the shared `akacross` runtime,
  and the MoonLoader libraries the menu reaches for on load (`moonloader`,
  `vkeys`, `inicfg`, `windows.message`). `ffi` and `bit` are LuaJIT built-ins
  and are not shipped.
