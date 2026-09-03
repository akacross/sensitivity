# sensitivity

Separate mouse-look speeds for normal camera movement and aiming in GTA San
Andreas / SA-MP. Aiming can also be overridden for each weapon group.

The values are direct multipliers: `1.00` is the game's original speed and
`0.50` is half speed. Normal and Aiming are independent; Aiming is not
multiplied by Normal.

![The sensitivity settings window](media/menu.png)

## Install

Drop the archive's contents into your `moonloader` folder, keeping the tree:

```text
moonloader/
  sensitivity.lua
  lib/akacross/...
  lib/mimgui/...
  lib/carbJsonConfig.lua
  resource/fonts/...
```

Requires GTA San Andreas 1.0 US, SA-MP 0.3.7, and MoonLoader 0.26 or newer.
The archive bundles mimgui, the shared runtime used by the menu, and the
MoonLoader libraries the menu loads at startup (`moonloader`, `vkeys`,
`inicfg`, `windows.message`), so it comes up on a clean install. `ffi` and
`bit` are LuaJIT built-ins and are not shipped.

## Commands

| Command | Does |
|---|---|
| `/sens` | Opens the settings window |
| `/sens on`, `/sens off` | Enables or bypasses look scaling |
| `/sens status` | Shows the multiplier active right now |
| `/sens look` | Releases the cursor for live testing while the window stays open |
| `/sens copy` | Copies the configured values to the clipboard |
| `/sens help` | Shows the command and keyboard reference |

## Controls

- `F6` opens the settings window.
- `F7` switches between menu interaction and live look testing.
- Hold `1` plus Left/Right to adjust Normal.
- Hold `2` plus Left/Right to adjust Aiming.
- Hold `3` through `8` plus Left/Right to adjust the six weapon groups.
- Hover a slider and scroll to nudge it; hold Shift for finer steps.

Opening SA-MP chat with `T` keeps the menu interactive, including while F7
test-look mode is active. Gameplay adjustment keys and keybind capture remain
blocked while you type.

## Settings

The window uses the same shared status card, title bar, tabs, keybind editor,
Interface scale control, cursor ownership and persistence layer as the other
akacross MoonLoader mods.

| Tab | Holds |
|---|---|
| Look | Normal and Aiming speeds, nudge size, presets and the eDPI readout |
| Per gun | Optional Aiming overrides for sniper, Deagle, shotgun, AK/M4, SMG and sawed-off |
| Keybinds | Rebindable menu and test-look keys |
| Interface | Pending UI scale with Apply and Revert |
| About | Live status and a concise control reference |

Config is stored in `config/sens/`. The namespace stays `sens` so upgrading
from the older `sens.lua` filename keeps every existing setting and keybind.

## How it works

The script scales the current frame's mouse delta through
`akacross.pad.scaleMouseDelta`. It does not write GTA's horizontal or vertical
mouse-acceleration settings, so it cannot leak a changed value into
`gta_sa.set`.

The slider range is anchored for the full drag. Re-centering it every frame
would move the scale underneath the mouse and make a held drag run toward a
clamp. UI scale is staged behind Apply because committing it rebuilds the font
atlas; that rebuild runs before the next ImGui frame so glyphs and widgets grow
together safely.

## Development

The release copy is synced from the MoonLoader working tree with:

```bash
./sync.sh
```

The complete menu and its input transitions are tested headlessly with
[moondev](https://gitlab.com/akacross/moondev).

## Licence

GPL-3.0. See [LICENSE](LICENSE).
