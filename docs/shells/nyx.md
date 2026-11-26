# nyx

nyx (`~/Projects/nyx`) is the owner's own Hyprland desktop shell: a
caelestia-derived Quickshell shell with swappable parts, a flat settings app
including Hyprland pages, and a generated Hyprland config. It is a standalone
project under GPL-3.0-or-later; dcli only installs it as one more shell.

| | |
|---|---|
| Module | `modules/shell-nyx.yaml` |
| Launch | `/usr/bin/nyx-shell -d`, else `~/Projects/nyx/bin/nyx -d` |
| Setup hook | none — the checkout is the source of truth |
| Update | `scripts/update-shells.sh nyx` reports only (the checkout is the owner's) |

The module declares the runtime packages: `bash`, `brightnessctl`, `hyprland`,
`qt6-declarative`, AUR `qt6-m3shapes-git`, `cliphist`, `wl-clipboard`,
`hyprsunset`, `hyprlock`, `imagemagick`, `util-linux` and AUR
`skwd-wall-v2-bin`. It deliberately does **not** declare `quickshell-git`: the
provider has one owner, `modules/shells-quickshell{,-git}.yaml`.

## Layout

| Path | What |
|---|---|
| `~/Projects/nyx` | Checkout, **source of truth**. `bin/nyx` resolves its own root and exports `QML_IMPORT_PATH` for `Nyx.Kit`. |
| `/usr/share/nyx` | Optional packaged tree (`packaging/PKGBUILD`, package `nyx-shell-git`). `bin/nyx` is still the launcher; `/usr/bin/nyx-shell` is a relative symlink to it. |
| `~/.config/nyx` | Settings and the first-run user layer: `settings.json`, `hypr/user/{input,monitors,workspaces,binds}.lua`, `hypr/gui.lua`, `hypr/appearance.lua`. Written by nyx, never by dcli. |
| `~/.local/state/nyx`, `~/.cache/nyx`, `~/.local/share/nyx` | nyx's state, cache and user parts/themes. Machine-local. |
| `dotfiles/hypr/shells/nyx/hyprland.lua` | Loader for nyx's own `hypr/nyx.lua`; adds only `SUPER + SHIFT + O`. |

`~/.config/hypr` stays dcli's: nyx's config is loaded, not copied, and its own
user layer is `~/.config/nyx/hypr/user/`. The loader deliberately does not use
the dcli `common.*` layer — gaps, borders, animations and rules are nyx theme
tokens, and the next theme switch owns them.

## The loader, and the checkout PATH

`hypr/nyx.lua` (see the checkout) is a complete config: base,
generated appearance, `user/*.lua`, then `gui.lua`. The dcli wrapper locates
`/usr/share/nyx` first and `~/Projects/nyx` second, then `dofile()`s it. A
`dofile()`d nyx sets `nyx.embedded`, so `base.lua` does not start a second
shell; `switch-shell.sh` owns the one start.

A checkout's binds call `nyx ipc action …`, and the checkout's `bin` is not on
`PATH`. For that case the loader prepends `<checkout>/bin` with `hl.env()`.
`hl.env()` calls `setenv()` in the Hyprland process, so a bind spawned after a
live switch finds the command without a relogin. The packaged tree needs no
entry: its patched config calls `nyx-shell`, which is `/usr/bin/nyx-shell` on
`PATH`. The checkout entry stays in Hyprland's `PATH` for the rest of the
session (there is no portable "restore the old PATH" on switching away); it is
harmless, but it does shadow Arch's unrelated `nyx` Tor monitor until the next
compositor start.

The wrapper catches a rejected nyx config (`xpcall`) and still registers the
switcher, so a bad user layer is reported on stderr instead of leaving the
desktop with no binds.

## Switch mechanics

`scripts/switch-shell.sh nyx`:

- matches `qs -p …/Projects/nyx` and `qs -p /usr/share/nyx` (and their
  `lock.qml` processes), never caelestia's `qs -c caelestia`;
- asks Quickshell's own CLI to kill the instance by config path
  (`qs kill -p <root>`), then falls back to the process match;
- launches `/usr/bin/nyx-shell -d` when the package is installed, otherwise
  `~/Projects/nyx/bin/nyx -d`. Both set the root and `QML_IMPORT_PATH` through
  `bin/nyx`.

The lock stays **hyprlock** (`SUPER + L`). nyx's own lock part is not approved
for the live session yet.

## Shared-surface audit

nyx writes only its own namespace: `~/.config/nyx`, `~/.local/state/nyx`,
`~/.cache/nyx`, `~/.local/share/nyx` and
`$XDG_RUNTIME_DIR/nyx/hypr-session-<signature>`. It does not write
`~/.config/hypr`, `~/.config/sddm`, GRUB, GTK/Qt theme files, the cursor or the
terminal prompt. No `shell-theme-state.sh` entry is needed.

## Before daily use

- **Rebuild Quickshell.** On 2026-11-26 `quickshell-git 0.3.2.r11` was built
  against Qt 6.12.0 while the system has Qt 6.12.1:
  `qs --private-check-compat` prints a compatibility warning. Rebuild with
  `paru -S --rebuild aur/quickshell-git` (or `scripts/switch-quickshell.sh`'s
  flow) before relying on any Quickshell shell, nyx included.
- **Copy the machine layer.** The first switch copies nyx's shipped
  defaults to `~/.config/nyx/hypr/user/`. It has no monitor names, layouts or
  personal binds yet; add them there (nyx never overwrites them).
- **Package names are not final.** nyx's own D83/D84 still leave
  `nyx-shell-git` / `nyx-shell` open; the loader accepts both the checkout and
  that installed layout.

## Rollback

```bash
scripts/switch-shell.sh caelestia
```

Then, to remove nyx again, on branch `feat/nyx-shell`:

```bash
git -C ~/.config/dcli revert feat/nyx-shell   # the one nyx commit
git -C ~/.config/dcli switch main              # or keep the branch for another try
git -C ~/.config/dcli branch -D feat/nyx-shell # optional: drop the branch
```

`~/.config/nyx` and the package (if installed) are kept; delete them by hand
for a complete wipe. `~/.config/hypr/shells/active.conf` is never edited by
this change; it stays `caelestia` until the owner switches.
