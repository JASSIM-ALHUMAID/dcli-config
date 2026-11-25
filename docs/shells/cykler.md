# cykler

[cykler01/cykler-caelestia](https://github.com/cykler01/cykler-caelestia), a
sibling fork of **caelestia-dots/shell** — the same shell family as
[caelestia](caelestia.md), with cykler's own additions (desktop widgets, sidebar
utilities, an AI launcher page, phone/updates panels).

The awkward part: cykler is a fork of the same upstream, so it runs as the
**same Quickshell config name** (`caelestia`), imports the same `Caelestia` QML
module, and reads the same `~/.config/caelestia` and `~/.local/state/caelestia`.
Only one of the two can be installed at a time. This repo therefore keeps one
`caelestia` identity and **swaps** it, rather than inventing a second one:

| | |
|---|---|
| Module | `modules/shell-cykler.yaml` |
| Packages | declared in the module (build deps, `qt6-m3shapes-git`, `caelestia-cli`, fonts, the feature groups the shell expects) |
| Launch | `caelestia shell -d` (Quickshell config `caelestia`) |
| Setup hook | `scripts/setup-cykler.sh` |
| Update | `scripts/update-cykler.sh` (or `scripts/update-shells.sh cykler`) |

## Layout

| Path | What |
|---|---|
| `~/.local/share/cykler-caelestia/repo` | Checkout, **source of truth**. origin `cykler01/cykler-caelestia`, branch `main` — no personal fork |
| `~/.local/share/cykler-caelestia/prefix` | The CMake install prefix (user-level: no `/usr`, no `/etc`) |
| `<prefix>/etc/xdg/quickshell/caelestia` | The built QML config — what `~/.config/quickshell/caelestia` points at while cykler is active |
| `<prefix>/lib/qt6/qml/Caelestia`, `<prefix>/lib/caelestia` | The built plugin and the CLI lib dir |
| `~/.local/share/cykler-caelestia/config` | cykler's **own** settings dir — what `~/.config/caelestia` points at while cykler is active |
| `~/.local/share/caelestia-fork/quickshell/caelestia` | The caelestia fork's QML — its permanent home after the one-time migration. The `~/.config` link decides which variant is active; do not delete this while caelestia is running |
| `~/.local/share/caelestia/hypr/hyprland.lua` | Its Hyprland config — the shared caelestia one (the registry record points both shells here) |

## The swap

Two symlinks change with the shell, and the plugin env changes with them:

| Active | `~/.config/quickshell/caelestia` | `~/.config/caelestia` | Plugin |
|---|---|---|---|
| caelestia | `~/.local/share/caelestia-fork/quickshell/caelestia` | `~/Projects/shell/real/caelestia-configs` | `~/.local/lib/qt6/qml` |
| cykler | `<prefix>/etc/xdg/quickshell/caelestia` | `~/.local/share/cykler-caelestia/config` | `<prefix>/lib/qt6/qml` |

`scripts/lib/shell-common.sh:activate_shell_variant` owns that swap;
`switch-shell.sh` calls it after the teardown and before `hyprctl reload`, so the
reload reads the incoming shell's `hypr-vars.lua` / `hypr-user.lua`. Every other
shell leaves the pair where it is.

Altogether it means cykler's `Caelestia` plugin is never mixed with the fork's
(`~/.local/lib/qt6/qml` also carries the fork's own `M3Shapes`, which would shadow
the packaged one), and the `caelestia` CLI keeps working unmodified: it hardcodes
`qs -c caelestia`, which is exactly what is running.

## Per-shell settings

Because `~/.config/caelestia` is swapped, each shell keeps its own:

- `shell.json`, `shell-tokens.json` — the two forks serialise **their own
  schema** over the whole file (`RootConfig::setupFileBackend` →
  `toJsonObject()`), so a shared file would silently reset the other shell's
  settings on every switch. cykler therefore starts from its own defaults.
- `hypr-vars.lua` — seeded once from the fork's copy, then independent.
- `hypr-user.lua` — seeded from the fork's, with its `hl.config({ env = ... })`
  block converted to `hl.env(...)` calls and pointed at cykler's prefix. The
  table form is silently ignored by Hyprland, which left every Hyprland-spawned
  `caelestia shell -d` on the session-wide fork plugin path and killed it with
  `ScrollGain is not a type`. The spawn env that actually decides which plugin
  loads is re-asserted by `~/.config/hypr/hyprland.lua` on every load, so a
  reload always follows the active variant. This is what a **cold login** uses:
  `execs.lua` starts `caelestia shell -d` through PATH with the compositor's
  environment.
- `cli.json` is deliberately **not** seeded: the fork's copy holds only
  `postHook` chains that call `sudo` into the SDDM theme and scripts that do not
  exist in cykler's config dir. Absent means nothing runs — dcli's GRUB, SDDM and
  terminal layers already follow `~/.local/state/caelestia`.

## Keybinds page

cykler's Nexus → Keybinds page reads the defaults from
`~/.config/hypr/variables.lua`. That file lives in the caelestia-dots clone, so
`setup-cykler.sh` links it through the `~/.config/hypr` symlink
(`dotfiles/hypr/variables.lua`, gitignored). Without it the page shows
"unavailable" rather than breaking.

## Update

`scripts/update-cykler.sh` fast-forwards the checkout and then **re-runs
`setup-cykler.sh`** — one build definition, incremental tree. When cykler is the
active shell it is stopped first, because `cmake --install` rewrites the live QML
tree and the plugin `.so` in place and quickshell's file watcher would reload a
half-updated config; it is relaunched through `switch-shell.sh` afterwards.

**Do not use cykler's own updater.** `install.sh`, `update.sh`, `rebuild.sh` and
`scripts/shell-update.sh` all configure `prefix=/` and install through `pkexec`;
the in-shell Nexus → Updates page runs `scripts/shell-update.sh` from
`<services.repoPath>`, which defaults to `~/Documents/Github/cykler-caelestia`
(not this checkout) and would install where the user-level QML shadows it. This
is already the house rule for every shell: never run an upstream installer.

Also never run `caelestia install` / `caelestia update` (the packaged CLI's
upstream-dots deploy): it `place_dir`s over `~/.config/hypr`, which here is a
**symlink into this repo**, and writes `starship.toml`, `fastfetch`, `foot`,
`btop` and `spicetify` on the way.

## Traps

| Trap | Why |
|---|---|
| The fork's own installers write through the QML link | `devfiles/install-user.fish` and `scripts/sync-live.sh` inside `~/Projects/shell/real` do `rm -rf` + copy. Run while cykler is active and they install the fork into cykler's prefix. `setup-caelestia.sh` swaps the identity back first; `activate_shell_variant` parks a real directory it finds there and re-links; `doctor.sh` fails while the path is not a symlink. |
| `caelestia shell -r` from a terminal opened under the other variant | It inherits that variant's `QML2_IMPORT_PATH` and loads the wrong plugin. Restart with `scripts/switch-shell.sh <name>`. |
| A Hyprland-spawned `caelestia shell -d` dies with `ScrollGain is not a type` | The compositor's env still points at the other variant's plugin. `~/.config/hypr/hyprland.lua` re-asserts the active shell's pair on every load; check its block against `variant_env()` in `scripts/lib/shell-common.sh`. |
| A launch dies with `Type ServiceLoader unavailable` / `Cannot load library … libcaelestia-servicesplugin.so` | A system soname bump orphaned a user-built link (sndio 1.10 → 1.11 broke the AUR `libcava`, 2026-11-23). `scripts/doctor.sh` ldd-checks both plugin trees; rebuild the owning package (`paru -S --rebuild libcava`). |
| A bind added in Nexus → Keybinds never fires | Nexus writes `customBinds` into `hypr-vars.lua`, and only its keybind viewer reads that table — nothing binds it. Put the bind in `hypr-user.lua` with `hl.bind(combo, hl.dsp...)`. |
| First switch starts from defaults | cykler's `shell.json` is fresh, so its wallpaper, bar layout and settings are its own defaults until configured. |
| Shared state | `~/.local/state/caelestia` (palette, wallpaper path) is shared on purpose: dcli's GRUB, SDDM and terminal layers read it, and it reflects whichever shell last set a wallpaper. |
| `caelestia-cli` is shared | Both QML trees use the one packaged CLI. If a cykler update needs a newer one, upgrade only after re-verifying the fork (`switch-shell.sh caelestia`, shell starts, no "not a type" errors). |
| Build cost | First build is a full Qt C++ build (~5–10 min) and the tree is ~1.5 GB, under the checkout's gitignored `build/`. |

## GRUB, SDDM, terminal

- **GRUB** — `material` by default (`STYLE_OF` has no cykler row; unlisted shells
  fall back to `DEFAULT_STYLE`), following the shared wallpaper state file.
- **SDDM** — `cykler|card|Rubik|20|28` in `render-sddm-theme.sh`. `locklike`
  would copy the *fork's* rendered conf, which cykler never regenerates (its
  `templates/` are not seeded); `card` renders from cykler's own palette.
- **Terminal** — cykler ships no prompt or greeting upstream, so it reads the
  caelestia-dots copies (`~/.local/share/caelestia/{starship.toml,fastfetch}`)
  and wears this repo's `main` templates like every other shell. Because it is a
  fork of caelestia, its `main` (caelestia's too) renders the dashboard
  from `dotfiles/terminal/_alt/<shell>/`: each shell's copy carries its own
  640 px `logo.png`, so the greeting uses the same high-resolution kitty logo as
  every other main shell, while the render identity stays under `main/<shell>/`.
  `--alt` is a harmless no-op on the pair. Its pixel
  greeting lives in `_pixel/cykler/` (the old notch art) and the temporary backup
  of the old main in `_legacy/cykler/`; `alt-v2` / `alt-v3` survive only as aliases
  for `main` / `pixel` in `scripts/lib/terminal-variants.sh`.
