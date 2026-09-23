# Changelog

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
