# novae

[novae-dots/shell](https://github.com/novae-dots/shell) (formerly
`cykler01/cykler-caelestia`), a sibling fork of **caelestia-dots/shell** — the
same shell family as [caelestia](caelestia.md), with novae's own additions
(desktop widgets, sidebar utilities, an AI launcher page, phone/updates panels).
Since **v1.0.0** the project is called novae, splits the C++ support code into
[caelestia-lib](https://github.com/novae-dots/lib), and ships its own C++
`caelestia` CLI from [novae-dots/cli](https://github.com/novae-dots/cli).

The awkward part: novae is a fork of the same upstream, so it runs as the
**same Quickshell config name** (`caelestia`), imports the same `Caelestia` QML
module, and reads the same `~/.config/caelestia` and `~/.local/state/caelestia`.
Only one of the two can be installed at a time. This repo therefore keeps one
`caelestia` identity and **swaps** it, rather than inventing a second one:

| | |
|---|---|
| Module | `modules/shell-novae.yaml` |
| Packages | declared in the module (build deps, `qt6-m3shapes-git`, fonts, the feature groups the shell expects; ftxui is built into the user prefix) |
| Launch | `caelestia shell start -d` — novae's own CLI from `<prefix>/bin`, Quickshell config `caelestia` |
| Setup hook | `scripts/setup-novae.sh` |
| Update | `scripts/update-novae.sh` (or `scripts/update-shells.sh novae`) |

## Layout

| Path | What |
|---|---|
| `~/.local/share/novae/repo` | Shell checkout, **source of truth**. origin `novae-dots/shell`, branch `main` — no personal fork |
| `~/.local/share/novae/lib` | `caelestia-lib` checkout (`novae-dots/lib`, branch `main`); the shell and CLI build against it |
| `~/.local/share/novae/cli` | C++ CLI checkout (`novae-dots/cli`, branch `main`) |
| `~/.local/share/novae/prefix` | The CMake install prefix for lib + CLI + shell (user-level: no `/usr`, no `/etc`) |
| `<prefix>/bin/caelestia` | The v1 C++ CLI — put ahead of `/usr/bin` only while novae is active |
| `<prefix>/etc/xdg/quickshell/caelestia` | The built QML config — what `~/.config/quickshell/caelestia` points at while novae is active |
| `<prefix>/lib/qt6/qml/Caelestia`, `<prefix>/lib/libcaelestia.so*` | The built shell plugin + `Caelestia.Ipc` QML from caelestia-lib |
| `<prefix>/lib/caelestia` | Helper binaries (`CAELESTIA_LIB_DIR`) |
| `<prefix>/share/caelestia/components` | Component manifests (`caelestia -v` reads these via `XDG_DATA_DIRS`) |
| `~/.local/share/novae/config` | novae's **own** settings dir — what `~/.config/caelestia` points at while novae is active |
| `~/.local/share/caelestia-fork/quickshell/caelestia` | The caelestia fork's QML — its permanent home after the one-time migration. The `~/.config` link decides which variant is active; do not delete this while caelestia is running |
| `~/.local/share/caelestia/hypr/hyprland.lua` | Its Hyprland config — the shared caelestia one (the registry record points both shells here) |
| `dotfiles/hypr/shells/novae/overrides.lua` | dcli override loaded after the upstream config: routes Nexus default-app keybinds through `scripts/launch-novae-app.sh` and binds Nexus `customBinds`/`customGestures` from `hypr-vars.lua` |

The old `~/.local/share/cykler-caelestia` tree is migrated once by
`setup-novae.sh` (`mv` to `~/.local/share/novae`) and its `hypr-user.lua` paths
are rewritten. The old build dir is cleared when its CMake cache still points at
the pre-rename source path.

## The swap

Two symlinks change with the shell, and the variant env changes with them:

| Active | `~/.config/quickshell/caelestia` | `~/.config/caelestia` | Plugin / CLI env |
|---|---|---|---|
| caelestia | `~/.local/share/caelestia-fork/quickshell/caelestia` | `~/Projects/shell/real/caelestia-configs` | `QML2_IMPORT_PATH` = `~/.local/lib/qt6/qml`, `CAELESTIA_LIB_DIR` = `~/.local/lib/caelestia`, system `/usr/bin/caelestia` (Python CLI) |
| novae | `<prefix>/etc/xdg/quickshell/caelestia` | `~/.local/share/novae/config` | `QML2_IMPORT_PATH` = `<prefix>/lib/qt6/qml`, `CAELESTIA_LIB_DIR` = `<prefix>/lib/caelestia`, `PATH` prefixed with `<prefix>/bin`, `XDG_DATA_DIRS` prefixed with `<prefix>/share` |

`scripts/lib/shell-common.sh:activate_shell_variant` owns the symlink swap;
`switch-shell.sh` calls it after the teardown and before `hyprctl reload`, so the
reload reads the incoming shell's `hypr-vars.lua` / `hypr-user.lua`. Every other
shell leaves the pair where it is. `switch-shell.sh:launch_caelestia_variant`
adds novae's `PATH` / `XDG_DATA_DIRS` for the spawned shell, and
`dotfiles/hypr/hyprland.lua` re-asserts them (stripping them for the fork) on
every reload so Hyprland-spawned processes and a cold login agree.

Altogether it means novae's `Caelestia` plugin is never mixed with the fork's
(`~/.local/lib/qt6/qml` also carries the fork's own `M3Shapes`, which would shadow
the packaged one), and novae's C++ CLI is never mixed with the fork's Python CLI:
the old `caelestia-cli` package stays installed for caelestia, while novae finds
its own binary through the variant `PATH`.

## Per-shell settings

Because `~/.config/caelestia` is swapped, each shell keeps its own:

- `shell.json`, `shell-tokens.json` — the two forks serialise **their own
  schema** over the whole file (`RootConfig::setupFileBackend` →
  `toJsonObject()`), so a shared file would silently reset the other shell's
  settings on every switch. The existing novae config is migrated from the old
  tree unchanged; v1.0.0 moves smart scheme settings into the CLI's
  `~/.config/caelestia/cli.json` (Nexus shows the new location).
- `hypr-vars.lua` — seeded once from the fork's copy, then independent.
- `hypr-user.lua` — seeded from the fork's, with its `hl.config({ env = ... })`
  block converted to `hl.env(...)` calls and pointed at novae's prefix. The
  table form is silently ignored by Hyprland, which left every Hyprland-spawned
  `caelestia shell -d` on the session-wide fork plugin path and killed it with
  `ScrollGain is not a type`. The spawn env that actually decides which plugin
  loads is re-asserted by `~/.config/hypr/hyprland.lua` on every load, so a
  reload always follows the active variant. The setup hook also appends
  `hl.env("PATH", ...)` / `hl.env("XDG_DATA_DIRS", ...)` pointing at
  `<prefix>/bin` and `<prefix>/share` for a **cold login**: `execs.lua` starts
  `caelestia shell -d` through PATH with the compositor's environment.
- `cli.json` is deliberately **not** seeded: the fork's copy holds only
  `postHook` chains that call `sudo` into the SDDM theme and scripts that do not
  exist in novae's config dir. Absent means nothing runs — dcli's GRUB, SDDM and
  terminal layers already follow `~/.local/state/caelestia`.

## Build notes (v1.0.0)

`setup-novae.sh` builds four things into the user prefix, in order, with no
sudo and no writes under `/usr` or `/etc`:

1. **ftxui 7.0.3** — the CLI's TUI dependency, built from source only when
   `<prefix>/lib/cmake/ftxui` is missing or older than 7 (Arch packages none).
2. **caelestia-lib** — configured with `-DINSTALL_SUDOERS=OFF` so the theme
   helper rules never touch `/etc/sudoers.d`; its helper binaries still install
   under `<prefix>/lib/caelestia/bin`.
3. **caelestia CLI** — the C++ replacement for the AUR Python `caelestia-cli`.
4. **novae shell** — plugin + QML tree. The shell plugin's module targets link
   `caelestia::caelestia` privately, so the build needs
   `-DCMAKE_CXX_FLAGS=-I<prefix>/include`; `CMAKE_INSTALL_RPATH=<prefix>/lib`
   makes the plugin find `libcaelestia.so.1`. After installing, the checkout's
   `scripts/prune-install.sh` removes QML files later versions dropped (they
   would otherwise shadow the new modules).

## Nexus default apps and keybinds

Nexus → Apps writes `general.apps.*` only to `shell.json`. The shell's own QML
reads that live, but upstream `keybinds.lua` launches the separate
`vars.terminal` / `vars.browser` / `vars.fileExplorer` / `vars.audioSettings`
strings from `hypr-vars.lua`, so a pick there never reached `SUPER + T/W/E` or
`CTRL + ALT + V`. `dotfiles/hypr/shells/novae/overrides.lua` rebinds those four
shortcuts to `scripts/launch-novae-app.sh`, which reads `shell.json` at press
time (including `launchPrefix`); a Nexus change therefore takes effect without
a Hyprland reload. The keybind combos still come from `variables`, so rebinding
them in Nexus is respected. Missing entries use the shell's own defaults
(`foot`, `thunar`, `pwvucontrol`, `mpv`); an empty browser means the desktop
default and falls through to `xdg-open about:blank`.

Two consumers still do not read `shell.json`: novae's C++ CLI
`caelestia app <name>` reads `~/.config/caelestia/config.json` (`apps.*`; absent
here, so its built-in `foot`/`firefox`/`codium`/`thunar`/`pavucontrol` defaults
apply), and desktop `xdg-open` uses `~/.config/mimeapps.list` (dcli's host
`default_apps`). Keep those in `hosts/all-shells.yaml` / `xdg-mime`.

Nexus → Keybinds reads defaults from `~/.config/hypr/variables.lua`. That file
lives in the caelestia-dots clone, so `setup-novae.sh` links it through the
`~/.config/hypr` symlink (`dotfiles/hypr/variables.lua`, gitignored). Without it
the page shows "unavailable" rather than breaking. Rebinding a `kb*` variable
works through upstream `hyprland.lua`'s merge and `keybinds.lua`; Nexus also
writes `customBinds` and `customGestures` into `hypr-vars.lua`, which upstream
consumes nowhere (the QML only displays them). `overrides.lua` registers both
with Hyprland, unbinding before each bind so a custom bind wins on a clash.

## Update

`scripts/update-novae.sh` fast-forwards the shell, lib and CLI checkouts (a
missing lib/CLI checkout is cloned by setup), then **re-runs `setup-novae.sh`**
— one build definition, incremental tree. When novae is the active shell it is
stopped first, because `cmake --install` rewrites the live QML tree and the
plugin `.so` in place and quickshell's file watcher would reload a
half-updated config; it is relaunched through `switch-shell.sh` afterwards.

**Do not use novae's own updater or installer.** `install.sh` (now in
novae-dots/dotfiles), `update.sh`, `rebuild.sh` and `scripts/shell-update.sh` all
configure `prefix=/` and install through `pkexec`/`sudo`; the v1.0.0 release says
updating from ≤ v0.5.0 needs that installer once to add lib + CLI, which this
script reproduces in the user prefix. The in-shell Nexus → Updates page runs
`<repo>/scripts/shell-update.sh` and `ShellUpdater.qml` only looks for the
checkout under `~/novae` or `~/Documents/Github/novae` — not
`~/.local/share/novae/repo` — so it would not manage this checkout even if it
ran. This is already the house rule for every shell: never run an upstream
installer.

Also never run `caelestia install` / `caelestia update` (the CLI's upstream-dots
deploy): it `place_dir`s over `~/.config/hypr`, which here is a **symlink into
this repo**, and writes `starship.toml`, `fastfetch`, `foot`, `btop` and
`spicetify` on the way. That applies to the fork's `/usr/bin/caelestia` and to
novae's `<prefix>/bin/caelestia` alike.

## Traps

| Trap | Why |
|---|---|
| The fork's own installers write through the QML link | `devfiles/install-user.fish` and `scripts/sync-live.sh` inside `~/Projects/shell/real` do `rm -rf` + copy. Run while novae is active and they install the fork into novae's prefix. `setup-caelestia.sh` swaps the identity back first; `activate_shell_variant` parks a real directory it finds there and re-links; `doctor.sh` fails while the path is not a symlink. |
| `caelestia shell -r` from a terminal opened under the other variant | It inherits that variant's `QML2_IMPORT_PATH` and loads the wrong plugin (and under caelestia it picks the Python CLI). Restart with `scripts/switch-shell.sh <name>`. |
| A Hyprland-spawned `caelestia shell -d` dies with `ScrollGain is not a type` | The compositor's env still points at the other variant's plugin. `~/.config/hypr/hyprland.lua` re-asserts the active shell's pair on every load; check its block against `variant_env()` in `scripts/lib/shell-common.sh`. |
| A launch dies with `Type ServiceLoader unavailable` / `Cannot load library … libcaelestia-servicesplugin.so` | A system soname bump orphaned a user-built link (sndio 1.10 → 1.11 broke the AUR `libcava`, 2026-11-23). `scripts/doctor.sh` ldd-checks both plugin trees; rebuild the owning package (`paru -S --rebuild libcava`). |
| A launch dies with `libcaelestia.so.1: cannot open shared object file` | The plugin was rebuilt without the prefix rpath. `setup-novae.sh` passes `CMAKE_INSTALL_RPATH=<prefix>/lib`; do not reuse a build dir configured for a system prefix. |
| Nexus default apps vs shortcuts / CLI / `xdg-open` | Nexus writes `shell.json`; dcli's `overrides.lua` + `launch-novae-app.sh` make `SUPER + T/W/E` and `CTRL + ALT + V` read it, but `caelestia app <name>` reads `config.json` and `xdg-open` reads `mimeapps.list` (dcli's host `default_apps`), so those can still show different apps. |
| A bind added in Nexus → Keybinds never fires | Upstream `keybinds.lua`/`gestures.lua` never read `customBinds`/`customGestures` — only Nexus's viewer does. dcli's `dotfiles/hypr/shells/novae/overrides.lua` binds them; do not drop that override (or keep the bind in `hypr-user.lua` instead). |
| First switch starts from defaults | novae's `shell.json` is fresh, so its wallpaper, bar layout and settings are its own defaults until configured. |
| Shared state | `~/.local/state/caelestia` (palette, wallpaper path) is shared on purpose: dcli's GRUB, SDDM and terminal layers read it, and it reflects whichever shell last set a wallpaper. The two CLIs write the same `cli.json`/scheme paths under `~/.config/caelestia` and `~/.local/state/caelestia`, which the per-shell config swap keeps mostly apart. |
| `caelestia-cli` is still installed | The AUR Python CLI belongs to the caelestia fork and stays on disk for it; novae must not accidentally run it. The variant `PATH` puts `<prefix>/bin` first and `hyprland.lua` strips it again on a switch to caelestia. Check `command -v caelestia` inside a shell to see which one a spawned process will use. |
| Build cost | First build is the C++ lib + CLI + shell (~5–10 min); each tree: lib, cli and repo under `~/.local/share/novae/`, build dirs are gitignored inside each checkout. |

## GRUB, SDDM, terminal

- **GRUB** — `material` by default (`STYLE_OF` has no novae row; unlisted shells
  fall back to `DEFAULT_STYLE`), following the shared wallpaper state file.
- **SDDM** — `novae|card|Rubik|20|28` in `render-sddm-theme.sh`. `locklike`
  would copy the *fork's* rendered conf, which novae never regenerates (its
  `templates/` are not seeded); `card` renders from novae's own palette.
- **Terminal** — novae ships no prompt or greeting upstream, so it reads the
  caelestia-dots copies (`~/.local/share/caelestia/{starship.toml,fastfetch}`)
  and wears this repo's `main` templates like every other shell. Because it is a
  fork of caelestia, its `main` (caelestia's too) renders the dashboard
  from `dotfiles/terminal/_alt/<shell>/`: each shell's copy carries its own
  640 px `logo.png`, so the greeting uses the same high-resolution kitty logo as
  every other main shell, while the render identity stays under `main/<shell>/`.
  `--alt` is a harmless no-op on the pair. Its pixel greeting lives in
  `_pixel/novae/` (the half-block rendering of the upstream mark); `alt-v2` /
  `alt-v3` survive only as aliases for `main` / `pixel` in
  `scripts/lib/terminal-variants.sh`.

The picker icon (`dotfiles/fuzzel/shell-icons/novae.png`) and both terminal
`logo.png` files come from upstream's `assets/logo.png` (the post-v1.0.0 Novae
mark, 8d3f58be); the terminal copy is cropped, scaled to 640 px and centred on
transparency like the other shells' logos.
