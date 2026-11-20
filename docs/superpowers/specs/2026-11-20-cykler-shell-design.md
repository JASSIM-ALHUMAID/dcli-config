# cykler — a second caelestia, side by side — design

Date: 2026-11-20

## Intent

Add [cykler01/cykler-caelestia](https://github.com/cykler01/cykler-caelestia) as an
eleventh picker entry, installed **for the user, not system-wide**, without
touching the existing caelestia fork (`JASSIM-ALHUMAID/my-caelestia`). Both stay
installed and switchable; each keeps its **own** `shell.json`,
`shell-tokens.json`, `hypr-vars.lua` and `hypr-user.lua`, so settings and
keybinds can be customised per shell.

The hard part is that the two are the same shell as far as everything around them
is concerned. They share the config name `caelestia`, the `Caelestia` QML module
URI, the `~/.config/caelestia` runtime dir and the caelestia-dots Hyprland config.
The design therefore keeps one `caelestia` identity at a time and swaps what that
identity points at, instead of inventing a second one.

## Goals

- `cykler` appears in the picker and `switch-shell.sh cykler` activates it.
- The install is user-level: no `sudo`, nothing under `/usr` or `/etc` written by
  this repo or by its update path.
- The fork keeps working exactly as it does today, and stays the default.
- Per-shell settings: `~/.config/caelestia` is swapped with the shell, so
  `shell.json`, `shell-tokens.json`, `hypr-vars.lua` and `hypr-user.lua` are each
  shell's own (seeded once from the fork's, then independent).
- Every existing gate passes: `tests/smoke.sh`, `--verify-config`,
  `switch-shell.sh --dry-run`, `doctor.sh`.

## Non-goals

- Replacing or modifying the caelestia fork, its checkout or its configs.
- A system-wide install (`/etc/xdg`, `/usr/lib`), which would need root and would
  be shadowed by the user-level QML dir anyway.
- cykler's optional add-ons: the SDDM theme (`--with login-screen`), its ananicy
  scheduling rule, and its KDE Connect / scrcpy / OCR feature groups. dcli owns
  SDDM and declares its own packages.
- cykler's own installer (`install.sh`), `update.sh`, `rebuild.sh` and the
  in-shell Nexus → Updates page: all assume a prefix of `/` and `pkexec`.

## Anti-goals

- One shared `shell.json`. Both forks rewrite the file from their own schema, so
  sharing it silently resets the other shell's settings on every switch.
- A second config name (`qs -c cykler`). cykler's own QML shells out to
  `caelestia wallpaper`, `caelestia scheme set` and `caelestia shell -r`, and the
  packaged CLI hardcodes `qs -c caelestia`; under another name its wallpaper,
  colour and restart paths break.
- Root-owned runtime state.

## Verified platform facts (2026-11-20)

- cykler's CMake defaults put everything under the install prefix:
  `INSTALL_QSCONFDIR=<prefix>/etc/xdg/quickshell/caelestia`,
  `INSTALL_QMLDIR=<prefix>/lib/qt6/qml`,
  `INSTALL_LIBDIR=<prefix>/lib/caelestia`. One `-DCMAKE_INSTALL_PREFIX` is enough
  for a user-level install.
- Quickshell resolves `~/.config/quickshell/<name>` before `/etc/xdg/...`, which
  is why the existing user-level fork shadows any system install.
- The packaged `caelestia` CLI (1.1.3) runs `qs -c caelestia` for every IPC
  subcommand and reads `~/.config/quickshell/caelestia` for the version.
- Both forks save `shell.json` by writing `toJsonObject()` over the whole file
  (`RootConfig::setupFileBackend` in the fork, the settings module in cykler):
  unknown keys are dropped, so one shared file cannot hold both schemas.
- cykler reads the same `~/.config/caelestia/{hypr-vars.lua,cli.json}` and the
  same `~/.local/state/caelestia/{scheme.json,wallpaper/path.txt}` as caelestia.
- The caelestia Hyprland config starts the shell from `hyprland.start` in
  `~/.local/share/caelestia/hypr/hyprland/execs.lua` (`hl.exec_cmd("caelestia
  shell -d")`), i.e. through PATH, with the env the compositor was started with.
  `~/.config/caelestia/hypr-user.lua` is where that env is set
  (`hl.config({env = ...})`, currently `~/.local/lib/qt6/qml` and
  `~/.local/lib/caelestia`). The `hyprland/*.lua` files are regular files, not
  symlinks into `~/.config/caelestia`.
- The fork's `cli.json` holds only `wallpaper.postHook` and `theme.postHook`,
  both a `sudo /usr/share/sddm/...` chain into `~/.config/caelestia/scripts/`
  and GRUB sync scripts. The packaged CLI runs them on every wallpaper/scheme
  change (`utils/theme.py`, `utils/wallpaper.py`).
- cykler's Nexus → Updates page runs `<services.repoPath>/scripts/shell-update.sh`
  with pkexec; `services.repoPath` defaults to
  `~/Documents/Github/cykler-caelestia`, which is not this checkout.
- cykler's Keybinds page reads defaults from `~/.config/hypr/variables.lua`,
  which this repo does not have (the file lives in the caelestia-dots clone).
- The fork installs its own `M3Shapes` into `~/.local/lib/qt6/qml`; the packaged
  `qt6-m3shapes-git` is in `/usr/lib/qt6/qml`. cykler must see the packaged one,
  the fork its own.
- All build dependencies are already installed: `cmake`, `ninja`, `python`,
  `taglib`, `qt6-multimedia`, `libqalculate`, `libpipewire`, `aubio`, `libcava`.
- The fork's `build-user` is 1.5 GB; `/home` has 11 GB free.

## Approaches considered

1. **Replace the caelestia slot.** Simplest and no swap, but it retires the
   fork's QML customisations — rejected by the user.
2. **Separate config name (`qs -c cykler`).** No swap, but breaks the shell's own
   CLI calls (see anti-goals) — rejected.
3. **System-wide install + swap.** Works, but needs root in setup and updates,
   and the user asked for user-level — rejected.
4. **User-level install + symlink swap + per-shell config dirs.** Chosen: one
   build per shell, no root, both keep their own settings, the CLI and all
   dcli helpers keep working because the running shell is always `caelestia`.

## Design

### Layout

| What | Where |
|---|---|
| cykler checkout | `~/.local/share/cykler-caelestia/repo` (`cykler01/cykler-caelestia`, branch `main`, no personal fork) |
| cykler install prefix | `~/.local/share/cykler-caelestia/prefix` |
| cykler QML | `<prefix>/etc/xdg/quickshell/caelestia` |
| cykler plugin / lib | `<prefix>/lib/qt6/qml/Caelestia`, `<prefix>/lib/caelestia` |
| cykler settings | `~/.local/share/cykler-caelestia/config` |
| parked fork QML | `~/.local/share/caelestia-fork/quickshell/caelestia` (the current real dir, moved once) |
| fork QML (active) | `~/.config/quickshell/caelestia` → parked fork dir |
| fork settings | `~/Projects/shell/real/caelestia-configs` (unchanged) |
| shared Hyprland config | `~/.local/share/caelestia/hypr/hyprland.lua` (both registry records point here) |

### The swap

Two symlinks are retargeted by `switch-shell.sh`, before `hyprctl reload` so the
reload reads the incoming shell's `hypr-vars.lua` / `hypr-user.lua`:

| Name | `~/.config/quickshell/caelestia` | `~/.config/caelestia` | `QML2_IMPORT_PATH` | `CAELESTIA_LIB_DIR` |
|---|---|---|---|---|
| caelestia | `~/.local/share/caelestia-fork/quickshell/caelestia` | `~/Projects/shell/real/caelestia-configs` | `~/.local/lib/qt6/qml` (+ inherited) | `~/.local/lib/caelestia` |
| cykler | `<prefix>/etc/xdg/quickshell/caelestia` | `~/.local/share/cykler-caelestia/config` | `<prefix>/lib/qt6/qml` only | `<prefix>/lib/caelestia` |

- `QML2_IMPORT_PATH` for cykler must **not** include `~/.local/lib/qt6/qml`: that
  would load the fork's `Caelestia` and `M3Shapes` instead of cykler's plugin and
  the packaged M3Shapes.
- The swap lives in `scripts/lib/shell-common.sh` as
  `activate_shell_variant <name>` (a no-op for every other shell), so
  `switch-shell.sh`, `--dry-run` and `doctor.sh` share one implementation.
  `switch-shell.sh` calls it after writing `active.conf` and before
  `hyprctl reload`; `--dry-run` prints what it would retarget.
- `launch_caelestia` / `launch_cykler` both run `caelestia shell -d`; only the
  env prefix differs.
- `MATCH_SPECS[cykler]` and `quit_cykler` are the caelestia ones: only one
  `caelestia` instance can run, and the teardown already kills every pattern.
- Any other shell leaves the pair where it is: neither dir is read by
  non-caelestia shells.

### Environment at login, and after a switch

`switch-shell.sh` sets the plugin env for the process it starts, but a **cold
login** does not go through it: `execs.lua` runs `caelestia shell -d` with the
env the compositor was started with. That env is set in
`~/.config/caelestia/hypr-user.lua` — which is swapped with the shell — so each
variant's copy carries its own paths:

- fork: `QML2_IMPORT_PATH=$HOME/.local/lib/qt6/qml`,
  `CAELESTIA_LIB_DIR=$HOME/.local/lib/caelestia` (already there).
- cykler: `<prefix>/lib/qt6/qml` and `<prefix>/lib/caelestia`.

`setup-cykler.sh` seeds cykler's `hypr-user.lua` from the fork's and rewrites
exactly those two lines; everything else (binds, input, AV1 decode) is copied.
`switch-shell.sh` still sets the same env explicitly, so a mid-session switch is
correct without a relogin.

Known limit, documented rather than shimmed: a `caelestia shell -r` typed into a
terminal that was opened under the *other* variant inherits that variant's env
and would load the wrong plugin. Restarting through `switch-shell.sh <name>` is
the supported path; `docs/shells/cykler.md` says so.

### One-time migration (in `setup-cykler.sh`)

`~/.config/quickshell/caelestia` is currently a real directory. The hook moves it
to the parked path, then creates the symlink for the **currently active** shell
(`active.conf`), so nothing changes for the running session. It is idempotent: a
symlink is left alone.

The same rule covers the two installers that write that path directly — the
fork's `devfiles/install-user.fish` and `scripts/sync-live.sh` — both do
`rm -rf` + copy and would replace the symlink with a real directory.
`activate_shell_variant` therefore treats a real directory at the QML path as a
fork install: it moves it over the parked fork dir and recreates the symlink
(loudly). `doctor.sh` fails while the path is not a symlink.

### `setup-cykler.sh`

Sourced from `lib/hook-common.sh`, `hook_behavior: once`, safe to re-run:

1. `clone_checkout` the repo into `~/.local/share/cykler-caelestia/repo`.
2. Configure and build with the user prefix, `cmake --build`, `cmake --install`
   (no sudo), with `-DVERSION=0.0.0-fork` when `git describe` finds no tag.
3. Seed `~/.local/share/cykler-caelestia/config` (only files that are absent):
   `hypr-vars.lua` and `hypr-user.lua` copied from the fork's
   `caelestia-configs`, with the two `env` lines rewritten to cykler's prefix
   (see "Environment at login"). **Not** `shell.json` / `shell-tokens.json`
   (schemas differ; cykler starts from its own defaults) and **not**
   `cli.json` (the fork's holds only `postHook` chains that `sudo` and call
   scripts that do not exist here; absent means no hook runs, which is what
   dcli wants — its GRUB/SDDM/terminal layers already watch the state files).
4. Do the one-time QML parking above.
5. `ensure_symlink` `~/.config/hypr/variables.lua` →
   `~/.local/share/caelestia/hypr/variables.lua` (absolute, like the existing
   `dotfiles/hypr/hyprland/scripts` link) so cykler's Keybinds page has defaults.
6. Print the next steps (switch, GRUB/SDDM re-render).

### Module and packages

`modules/shell-cykler.yaml`, `post_install_hook: scripts/setup-cykler.sh`,
`hook_behavior: once`. `packages:` = what cykler's `install-deps.sh` marks
required: `cmake ninja python taglib qt6-shadertools qt6-base qt6-declarative
qt6-imageformats qt6-multimedia libqalculate libpipewire aubio libcava
caelestia-cli ttf-material-symbols-variable ttf-rubik-vf
ttf-cascadia-code-nerd` plus the runtime ones it assumes (`ddcutil`,
`brightnessctl`, `networkmanager`, `lm_sensors`, `power-profiles-daemon`,
`swappy`, `fish`). No quickshell provider — `shells-quickshell-git` owns it.
Optional feature groups are deliberately not declared; they are opt-in.

### Update path

- `scripts/update-cykler.sh`: `require_checkout`, `fast_forward_pull`, then —
  when cykler is the active shell — `quit_cykler` (so quickshell's file watcher
  never sees a half-written tree and no running process holds the old plugin),
  `cmake --build`, `cmake --install` with the same user prefix, and a relaunch
  through `switch-shell.sh cykler`. When cykler is not active it installs
  straight into the idle prefix. It never calls the fork's `update.sh` /
  `rebuild.sh`.
- `update-shells.sh`: `CHECKOUT_RECORDS` entry
  `cykler|~/.local/share/cykler-caelestia/repo|update-cykler.sh`.
- `doctor.sh`: `CHECKOUTS` entry for the checkout; a warning when
  `/etc/xdg/quickshell/caelestia/shell.qml` exists (a system install that the
  user-level QML shadows, i.e. an inert duplicate); a failure when
  `~/.config/quickshell/caelestia` is not a symlink.
- The in-shell Nexus → Updates page is **left visible but documented as not the
  update path**: it runs `<services.repoPath>/scripts/shell-update.sh` with
  pkexec, and `repoPath` defaults to `~/Documents/Github/cykler-caelestia`,
  which is not this checkout, so it fails before touching anything. Even with
  the path fixed it would `pkexec`-install to `/etc/xdg`, which the user-level
  QML shadows. `docs/shells/cykler.md` says so, and `doctor.sh` flags the
  shadowed copy.
- `caelestia install` / `caelestia update` (the packaged CLI's upstream-dots
  deploy) must never run: they would `place_dir` over `~/.config/hypr`, which is
  a symlink into this repo. This is already the house rule for every shell
  ("do not run upstream's installer"); `docs/shells/cykler.md` repeats it.
- `caelestia-cli` is a **shared** dependency. The module declares it (1.1.3
  installed). If cykler's build or a runtime check needs a newer one, the
  upgrade is allowed only with a fork re-verify (`switch-shell.sh caelestia`,
  shell starts, no "not a type" errors); rollback is a downgrade plus the same
  check.

### Theming layers

- **Wallpaper** (`lib/wallpaper.sh`): `cykler|text|.local/state/caelestia/wallpaper/path.txt|`
  — the same file the shared `caelestia` CLI writes.
- **Palette** (`lib/palette.sh`): `cykler|.local/state/caelestia/scheme.json|$JQ_CAELESTIA`.
- **SDDM** (`render-sddm-theme.sh`): `cykler|card|Rubik|20|28`. `card` uses the
  generic renderer with cykler's own palette; `locklike` would copy the fork's
  `~/.local/state/caelestia/theme/sddm-theme.conf`, which cykler never
  regenerates (its `templates/` are not seeded).
- **GRUB**: default `material` style, no style-table entry.
- **Terminal** (`lib/terminal-theme.sh`): cykler ships no prompt/greeting, so
  `UPSTREAM_STARSHIP[cykler]=~/.local/share/caelestia/starship.toml` and
  `UPSTREAM_FASTFETCH[cykler]=~/.local/share/caelestia/fastfetch` (the dots
  clone both shells already read). New `dotfiles/terminal/_alt-v2/cykler/`
  (`starship.toml`, `fastfetch/{config.jsonc,logo.png}`) and
  `dotfiles/terminal/_alt-v3/cykler/fastfetch/{config.jsonc,logo.txt}`, built
  from cykler's own identity: the `assets/logo.svg` mark and its notch/aurora
  surfaces. `_alt-v3` must match `_alt-v2` module-for-module apart from the logo.
- **Theme state** (`shell-theme-state.sh`): no change — it snapshots per registry
  name and cykler writes the same shared GTK/Qt surface caelestia does.

### Registry, picker, icon

- `dotfiles/hypr/shells/registry`: `cykler|~/.local/share/caelestia/hypr/hyprland.lua|cykler.svg|<blurb>`
  immediately after `caelestia`.
- `dotfiles/fuzzel/shell-icons/cykler.svg`: cykler's `assets/logo.svg`.
- `dotfiles/fuzzel/shell-picker.ini`: `lines=` 10 → 11.
- `tests/smoke.sh`: `EXPECTED_SHELLS` gains `cykler` after `caelestia`.
- `hosts/all-shells.yaml`: `shell-cykler` in `enabled_modules`.

### Docs

- New `docs/shells/cykler.md` (launch, paths, the swap, per-shell settings, the
  disabled updater, the trap below).
- Rows in `docs/shells/README.md` (launch table, "Every setup hook clones MY
  fork" table — cykler is upstream, like xenon/ryoku), the root `README.md` shell
  table, and `docs/shells/atlas.html` (index link, summary row, section).
- `docs/ARCHITECTURE.md`: rows for the new paths, a packaging bullet, and the
  caelestia/cykler swap in the "Where everything lives" notes.

## Risks and traps

- **The fork's installers write through the active symlink.** Running
  `devfiles/install-user.fish` *or* `scripts/sync-live.sh` while cykler is active
  would install the fork into cykler's QML dir. `setup-caelestia.sh` activates
  the caelestia pair before installing; `activate_shell_variant` re-parks a real
  directory it finds at the QML path; `docs/shells/cykler.md` states the rule.
- **First switch starts from defaults.** cykler's `shell.json` is fresh, so its
  wallpaper, bar layout and settings are its own defaults until configured. The
  shared GTK/Qt surface is written by the packaged CLI's own theme step on the
  next scheme/wallpaper change, so no stale-colour fix-up is needed at setup.
- **Shared state files.** `~/.local/state/caelestia` (palette, wallpaper path)
  stays shared by design: dcli's GRUB/SDDM/terminal layers read it, and it
  reflects whichever shell last set a wallpaper.
- **Build cost.** First build is a full Qt C++ build (~5–10 min); the tree is
  ~1.5 GB. `update-cykler.sh` reuses it incrementally.
- **Terminal restarts.** `caelestia shell -r` from a terminal opened under the
  other variant uses that variant's plugin path; restart through
  `switch-shell.sh` instead (documented, not shimmed).

## What is left to the builder

- The exact `_alt-v2` / `_alt-v3` artwork and prompt layout (the identity is
  given above; the composition is the builder's).
- The picker blurb wording.
