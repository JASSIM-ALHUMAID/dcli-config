# omarchy

DHH's Hyprland desktop, run here as **a shell, not a distribution**. That
distinction is the whole story of this page.

| | |
|---|---|
| Module | `modules/shell-omarchy.yaml` |
| Source | git checkout, no package — `~/.local/share/omarchy` |
| Version | `4.0.0` RC (version file: `4.0.0.alpha`), branch `quattro` |
| Launch | `quickshell -n -p $OMARCHY_PATH/shell` |
| Config | `~/.config/omarchy/shell.json` (bar layout, plugins, idle timers) |
| Upstream | [basecamp/omarchy](https://github.com/basecamp/omarchy) — no personal fork |
| Setup hook | `scripts/setup-omarchy.sh` |
| Update | `scripts/update-omarchy.sh` |

## Why v4 and not the stable release

The tagged releases (v3.8.4 and back, branch `master`) are **waybar + walker +
mako + swaybg, configured with `.conf` files**. That is a second bar/launcher
stack and a config format this setup does not use — Hyprland loads
`hyprland.conf` *or* `hyprland.lua`, never both, and this machine is all-Lua.

`quattro` (the default branch, v4.0.0 RC) replaced that entire stack with
**one Quickshell instance**. Bar, launcher, notifications, OSD, polkit agent and
panels are all plugins inside a single process, and the Hyprland config became
Lua. `quickshell-git` — already the provider enabled here — is what it wants.
So the fit is architectural, not a coincidence, and the older stable line would
have been the harder integration.

The cost: **it moves daily (RC as of 2026-08-13).** Expect `update-omarchy.sh` to be
routine, and expect keybinds and `shell.json` keys to shift under you.

## We never run `install.sh`

omarchy is a distro installer, not a dotfiles repo. `install/config/` alone sets
up sddm, plymouth, snapper snapshots, ufw, docker, PAM lockout limits and a
chromium policy directory under `/etc` and `/usr`; `config/` overwrites
`~/.config` for alacritty, foot, ghostty, btop, git, tmux, lazygit and nvim —
every one of which is dcli-symlinked here, so it would write straight into this
repo's dotfiles or clobber them.

`setup-omarchy.sh` reproduces by hand the only two user-level steps that matter:
the checkout, and the theme seed from `install/user/theme.sh`.

### First-run is deliberately marked done

omarchy's `autostart.lua` calls `omarchy-first-run` on **every** session start.
On a machine that was not installed by `install.sh`, most of what it does is
wrong:

- installs pacman post-update hooks (voxtype, fingerprint setup)
- `systemctl --user enable --now` on five units (`bt-agent`,
  `omarchy-sleep-lock`, …) that only exist if the omarchy package installed them
- **gsettings the GTK theme, colour scheme and icon theme for the whole user
  session** — i.e. for every other shell too
- applies "speaker tuning" aimed at specific laptop hardware

The hook pre-creates `~/.local/state/omarchy/done/first-run-user`, which is
omarchy's own skip mechanism (`bin/omarchy-done`), so nothing is patched and a
`git pull` stays a fast-forward. Run `omarchy-first-run --force` by hand if you
ever want it.

### Theming still reaches outside omarchy

`omarchy-theme-set` fans out to editors and the desktop on every theme change.
The hook sets omarchy's own opt-out flags for the editor half:

```
~/.local/state/omarchy/toggles/skip-{vscode,vscode-insiders,codium,cursor}-theme-changes
```

**Not opted out** (there is no toggle for it): `omarchy-theme-set-gnome`, which
gsettings `gtk-theme`, `color-scheme` and `icon-theme`. Changing the omarchy
theme therefore changes the GTK look of *every* shell on this machine. That is
the one cross-shell side effect this integration leaves in place — it is
cosmetic and reversible with `gsettings`, and blocking it would mean patching
the checkout.

## Layout

| Path | What | Created by |
|---|---|---|
| `~/.local/share/omarchy` | the checkout — this is `$OMARCHY_PATH` | `setup-omarchy.sh` |
| `$OMARCHY_PATH/shell` | the Quickshell shell: `shell.qml` + `plugins/` | upstream |
| `$OMARCHY_PATH/bin` | ~150 `omarchy-*` scripts; the QML calls them by bare name | upstream |
| `$OMARCHY_PATH/default/hypr/*.lua` | Hyprland defaults, entered via `bootstrap.lua` | upstream |
| `$OMARCHY_PATH/themes/` | the 22 shipped themes | upstream |
| `~/.config/omarchy` → `dcli/dotfiles/omarchy` | `shell.json`, `hooks/`, `extensions/`, user `themes/` | `link-dotfiles.sh` |
| `~/.local/state/omarchy` | generated: `current/theme`, `toggles/`, `done/` | `omarchy-theme-set`, the shell |

`~/.local/state/omarchy` is **not** linked into this repo. It is per-machine
generated state, and `current/theme` is a path-dependent symlink into the
checkout. `dotfiles/omarchy/{plugins,themes}/` are gitignored because
`omarchy plugin add` and `omarchy theme install` clone git repos into them.

## `$OMARCHY_PATH` — this is the main trap, and it bit once already

Upstream defaults it to `/usr/share/omarchy`, the path its own package installs
to. We run from a checkout, so without the variable every `omarchy-*` script and
`default/hypr/bootstrap.lua` looks in a directory that does not exist.

The mistake worth not repeating: **do not source this from the environment at
all.** `os.getenv()` in a Hyprland Lua config runs at config **parse** time, so a
login-scoped variable is not reliably there — and worse, a variable that is set
to the *wrong* thing silently beats any fallback. Two things break on a bad
path, and **only the first one is loud**:

| Consumer | On a bad path |
|---|---|
| `bootstrap.lua` → `package.path` | `module 'default.hypr.omarchy' not found`; the config dies, so nothing after it registers either |
| `paths.lua` → `paths.omarchy_path` | `bindings.lua` and `apps.lua` pass it to `require_all.files()`, which shells out to `find <dir>`. A nonexistent directory yields no files and **no error**: zero keybinds, silently |

### How it actually broke, once

An earlier `dotfiles/environment.d/60-omarchy.conf` (since **deleted**) set:

```
OMARCHY_PATH=%h/.local/share/omarchy
```

`environment.d` expands `$VAR` and `${VAR}`, but **`%h` is a systemd *unit-file*
specifier and is not expanded here** — `environment.d(5)`: "no other elements of
shell syntax are supported." So the variable held the literal string `%h/...`,
which outranked the correct default, and after a reboot the desktop came up with
**3 binds instead of 216**. `hyprctl configerrors` was empty. The repo's
pre-existing `50-caelestia-qml.conf` had the right pattern all along: plain
absolute paths, no specifiers.

### What it does now

`shells/omarchy/hyprland.lua` resolves the path itself and *injects* it:

1. `has_bootstrap(dir)` probes for `<dir>/default/hypr/bootstrap.lua`.
   `$OMARCHY_PATH` is used **only if it passes**; otherwise
   `~/.local/share/omarchy`. A set-but-wrong value can no longer win.
2. If neither passes, it `error()`s with "run scripts/setup-omarchy.sh" — because
   the alternative is a desktop that looks up but has almost no keybinds.
3. It prepends the checkout to `package.path` and replaces
   `package.loaded["default.hypr.paths"]` with the table upstream builds, field
   for field. Both must happen **after** the `dofile` of `bootstrap.lua`, which
   clears `package.loaded` for the `default.hypr` prefix on every reload, and
   which applies its own `/usr/share/omarchy` fallback independently.

Verified against `%h/...`, unset, empty, relative, and a real-but-wrong directory
— the full bind count in every case (230 as of 4.0.0 RC, 2026-08-13; it grows as
upstream adds binds); missing checkout errors loudly.

There is **no `environment.d` file for omarchy, deliberately.** omarchy's own
`default/hypr/envs.lua` does the runtime half — `hl.env("OMARCHY_PATH", …)` plus
its `bin/` at the front of `PATH` for every client Hyprland spawns — so terminals
opened from the session get `omarchy-*` on `PATH` and **no relogin is needed**.
The only gap is a bare tty or ssh session that is not descended from Hyprland,
where `OMARCHY_PATH` is simply unset; nothing here needs it there.

## The Hyprland config is a loader

`dotfiles/hypr/shells/omarchy/hyprland.lua` is not a standalone config like
dms/noctalia/end4/end4pc. It runs omarchy's own config and layers on top:

```
bootstrap.lua          sets package.path to three roots:
                       ~/.local/state/?.lua, ~/.config/?.lua, $OMARCHY_PATH/?.lua
default.hypr.omarchy   helpers, autostart, bindings, envs, looknfeel, input,
                       windows, + require_optional omarchy.current.theme.hyprland
<house layer>          monitor, input (+ gestures), animations, four binds (below)
default.hypr.toggles   runtime toggle state; must be last
```

The house layer is `shells/omarchy/hyprland/{monitor,input,animations,keybinds}.lua`,
`dofile()`d from the loader. `monitor.lua` and `input.lua` in turn `dofile()` the
shared `dotfiles/hypr/common/{monitor,input,gestures}.lua` by absolute path (never
`require`, for the reason below), so the `us,ara` layout and monitor default are
written once for every standalone shell.

### Trap: `~/.config/?.lua` is on package.path

That is this repo's **shared** `dotfiles/hypr/` directory, used by all eight
shells. omarchy's own user config does `require("hypr.bindings")`,
`require("hypr.monitors")` and so on — meaning if
`dotfiles/hypr/{monitors,input,bindings,looknfeel,autostart}.lua` ever exist,
they start loading. Do not create files with those names, and use `dofile`
rather than `require` for anything of ours.

### Trap: two binds on one combo both fire

omarchy binds nearly every `SUPER` combination. The house layer is deliberately
tiny for that reason, and every override `hl.unbind`s first:

| Combo | omarchy | here | why |
|---|---|---|---|
| `SUPER + SPACE` | omarchy menu | **unbound** | it is the us/ara layout toggle on every shell here (`grp:win_space_toggle`) |
| `SUPER + Super_L` | — | omarchy menu | where noctalia's launcher lives too |
| `SUPER + SHIFT + O` | Obsidian | shell switcher | the way out of the shell; every shell must have it |
| `SUPER + T` | float toggle | terminal | house alias |
| `SUPER + Q`, `+B`, `+E`, `+R` | free | close / brave / thunar / thunar | free combos, no unbind needed |

**Everything else stays omarchy's.** That is the point of loading its config at
all. Worth knowing, because it differs from the other shells:

- `SUPER + W` closes the window (it opens zen elsewhere here)
- `SUPER + RETURN` opens a terminal via `omarchy-launch-terminal` →
  `xdg-terminal-exec`, which resolves from the XDG default, not from a
  hardcoded `wezterm-gui`
- input defaults come from omarchy's `input.lua`, which derives `kb_layout` from
  `/etc/vconsole.conf`; the house layer re-asserts `us,ara` and `ctrl:nocaps`
  after it

Check for accidental doubles with:

**`hyprctl binds -j` did not work here on 0.56** — it emitted invalid JSON whenever
binds carried descriptions (it shifts keys against values: `"keycode": XF86AudioRaiseVolume`
unquoted, `"allow_input_capture": Volume up`). omarchy sets a description on
nearly all of its binds, so every `hyprctl binds -j | jq …` recipe failed under it.
Hyprland 0.57 parses `-j` fine under caelestia (168 binds), but that is untested
under omarchy, so the plain-text recipe stays as the defensive default:

```bash
hyprctl binds | awk '
  /^bind/          { type=$0; mod=""; key="" }
  /^\tmodmask:/    { mod=$2 }
  /^\tkey:/        { line=$0; sub(/^\tkey: /,"",line); key=line }
  /^\tdispatcher:/ { print type"  modmask="mod"  key="key }
' | sort | uniq -d
```

Note the `key:` value must be taken whole — omarchy's workspace binds render as
`key: SUPER + code:10`, so splitting on whitespace collapses them all to `SUPER`
and reports six duplicates that do not exist.

**`ALT + TAB` and `ALT + SHIFT + TAB` legitimately appear in that output.**
omarchy binds each of them twice on purpose (`default/hypr/bindings/tiling.lua`
lines 44–47: cycle the window *and* bring it to the top), and both firing is the
intent. Anything else in the list is a real collision. Verified 2026-07-29: the
house layer adds none.

## Packages

The module installs runtime deps only — the shell is a checkout, not a package —
and declares them all in `packages:` (not in the setup hook: hooks run once, module
packages are re-checked every sync). That includes `imv` (image viewer), `dua-cli`
(disk-usage action), `xdg-terminal-exec` (`extra`; how `omarchy-launch-terminal`
resolves a terminal), `foot` (screensaver terminal), and the AUR packages
`yaru-icon-theme` and `tensaku` (screenshot annotator). `aur/omarchy` is a
placeholder stub, and omarchy's real packages live in its own repo at
`pkgs.omarchy.org`, which this machine does not add.

**`quickshell-git` is in omarchy's package list and deliberately not in the
module's.** The provider has exactly one owner
(`modules/shells-quickshell{,-git}.yaml`) — see
[../PACKAGE-CONFLICTS.md](../PACKAGE-CONFLICTS.md).

Also excluded, and why: the apps omarchy is opinionated about (chromium,
obsidian, libreoffice, nautilus, evince, kdenlive, obs-studio, …), the
toolchains it preinstalls (docker, ruby, rust, mise, luarocks, dotnet), the
system decisions (sddm, plymouth, uwsm, hyprland itself — all already handled
here), and its other repo-only packages (`aether`, `omacut`, `omawrite`,
`cliamp`, `tobi-try`, `omarchy-nvim`), which back entries in `omarchy-menu`
rather than the shell. If one of those turns out to be load-bearing for the bar,
record it here before adding it to the module.

## Video wallpapers (`owe`)

The login intro and the wallpaper crossfade are **not** in the shell's QML alone:
the shell calls `owe`, a separate wallpaper engine that omarchy lists in
`install/omarchy-base.packages`. A checkout-only setup has no `owe`, so the
intro scripts resolve the clip (a matching `backgrounds/intros/<stem>.mp4`) and
then fail soft — you get the still, no intro and no transition.

`setup-omarchy.sh` therefore clones [omacom/owe](https://github.com/omacom/owe)
into `~/.local/src/owe` and runs `packaging/install.sh`. That installer builds
and tests upstream (meson + Qt suites), installs `owe`, `owed` and `owe-render`
into `~/.local/bin` and writes the `owed.service` user unit into
`~/.config/systemd/user/`. No sudo and no `/etc/pacman.conf` change: the AUR
copy (0.2.10) is stale, and omarchy's own pkg repo is not added here. The
optional root-owned theme-set hook is skipped; the daemon watches the background
symlink directly. Its runtime/build deps are in the module's `packages:`.

**Its lifecycle belongs to the shell, not the session.** The installer enables
`owed.service` in `graphical-session.target`, which makes its renderer cover
whatever shell is active — with caelestia running, `owe-background` sits over
`caelestia-background`. Both the setup hook and `update-omarchy.sh` therefore
disable that autostart again and stop the copy the installer just started,
unless omarchy is the live shell. `switch-shell.sh` starts it in `launch_omarchy`
and stops it in `quit_omarchy`; a cold boot into omarchy starts it from a
`hyprland.start` handler in `shells/omarchy/hyprland.lua` (that event does not
re-fire on `hyprctl reload`, so it cannot fight the switcher).

`scripts/update-omarchy.sh` re-runs the same installer after pulling the shell,
even when the shell itself did not move, so owe follows its own release cadence.
The QML lock-feed plugin lands in `~/.local/lib/qt6/qml`; a theme must add that
path to `QML_IMPORT_PATH` before importing `Owe.LockFeed`.

## Theme assets (stills, intros, loops)

The media itself is also external: `omarchy-themes-backgrounds`,
`omarchy-themes-intros` and `omarchy-themes-loops` are three separate repos with
their own date-tagged releases. Upstream installs them into
`/usr/share/omarchy/themes/<theme>/backgrounds/`, which this checkout-only setup
does not have. `scripts/update-omarchy-assets.sh` clones the three repos into
`~/.local/src/` and syncs them into `~/.local/share/omarchy-themes/<theme>/backgrounds/`
(with `intros/` and `loops/` subdirs), then copies the media into the staged
theme under `~/.local/state/omarchy/current/theme/` so newly arrived files show
up immediately. A full `omarchy-theme-refresh` would also retint every app and
fails here on upstream's missing browser-policy helper, so only staging is done.
It is called
by both `setup-omarchy.sh` and `update-omarchy.sh`; run it with `--status` to
see each repo's HEAD without changing anything.

`OMARCHY_PACKAGED_THEMES_PATH` points omarchy at that prefix — set once in
`shells/omarchy/hyprland.lua` via `hl.env` and again in `switch-shell.sh`'s
launch env, since `omarchy-theme-set` and `omarchy-theme-bg-boot-intro` both
read it when staging a theme. Without it those scripts fall back to
`/usr/share/omarchy/themes` and silently see no assets.

Coverage upstream: 23 themes, 98 stills, 26 intros (23 themes) and 8 loops
(8 themes / 8 stills). A loop replaces its same-named still only while
animations are on and the machine is on AC power.

## Health check

On Hyprland 0.57 `--verify-config` for omarchy **segfaults on exit (status
139)** — seen 2026-10-31, and at HEAD with no local changes. The trace is
teardown, not parsing: `CConfigManager::~CConfigManager → cleanTimers →
CEventLoopManager::removeTimer`; omarchy's Lua registers timers and verify mode
has no event loop to remove them from. omarchy also sets
`debug.enable_stdout_logs = 0`, so the verdict line never prints. Treat a 139
with no Lua error before it as "parsed"; the authoritative check is
`hyprctl configerrors` in a live omarchy session. Every other shell still
prints `config ok`.

```bash
scripts/doctor.sh                        # checkout, links, provider, configerrors
scripts/update-shells.sh --status omarchy
DCLI_HYPRMOD_SHELL=omarchy Hyprland --verify-config -c ~/.config/hypr/hyprland.lua   # see note below

# checkout and version
git -C ~/.local/share/omarchy log -1 --oneline
cat ~/.local/share/omarchy/version

# the binds are the real health signal: hundreds (230 as of 4.0.0 RC), not 3.
hyprctl binds | grep -c '^bind'
hyprctl configerrors                     # empty when clean

# omarchy-* reachable from a terminal opened inside the session (this comes from
# omarchy's own envs.lua, NOT from environment.d — there is no file for it).
command -v omarchy-menu

# theme seeded
cat ~/.local/state/omarchy/current/theme.name
readlink ~/.local/state/omarchy/current/background

# video wallpaper engine: disabled session-wide, active only while omarchy runs
owe --version
systemctl --user is-enabled owed.service   # "disabled" (not in graphical-session.target)
systemctl --user is-active owed.service    # active in omarchy, inactive elsewhere
owe status | jq -r '"\(.source_kind) \(.source_path) intro=\(.intro)"'

# external theme assets: each repo's HEAD, and the staged loops/intros
scripts/update-omarchy-assets.sh --status
find ~/.local/state/omarchy/current/theme/backgrounds -mindepth 2 -type f | sort

# the shell loads at all, without touching the session's active shell
timeout 10 env OMARCHY_PATH=~/.local/share/omarchy \
  PATH=~/.local/share/omarchy/bin:$PATH \
  quickshell -n -p ~/.local/share/omarchy/shell 2>&1 | grep 'Configuration Loaded'

# once active
hyprctl configerrors                     # empty when clean
pgrep -af "quickshell -n -p .*omarchy/shell"
```

Two warnings are normal on a dry run while another shell is active — the
notification server and the polkit agent are already registered by it. They go
away once omarchy is the only shell running.

## Lock screen, screensaver, icon font — the three checkout-vs-package gaps

A real Omarchy install ships these through its Arch packages; a checkout gets
none of them. All three were found the hard way (2026-08-13, 4.0.0 RC):

**Lock screen.** The shell *refuses to lock* — silently, logging
`lock-denied: missing-pam` — unless `/etc/pam.d/omarchy-lock-password` exists
(`shell/plugins/lock/Service.qml` watches that exact path; a deliberate
failsafe so a lock can never engage that could not be unlocked). One-time fix:

```bash
sudo env PATH=~/.local/share/omarchy/bin:$PATH \
  ~/.local/share/omarchy/bin/omarchy-apply-lock
```

It also writes `omarchy-lock-fingerprint` if fprintd has enrolled fingers.
`omarchy-shell lock status` reports `passwordPam: true` immediately after —
the QML FileView watches the path, no restart needed. Idle-lock (300s) comes
from the shell's idle service and needs nothing else.

**Screensaver.** Three blockers. (1) It is drawn by `ttfx`, which exists only in
omarchy's package repo — build it from the official source instead:
`cargo install --git https://github.com/omacom-io/ttfx --locked`. (2) Upstream
`omarchy-launch-screensaver` hard-refuses unless the *default* terminal
(`xdg-terminal-exec --print-id`) is alacritty/foot/ghostty/kitty/wezterm — ours is
wezterm. `scripts/omarchy-shims/omarchy-launch-screensaver` (on the shell's
PATH ahead of the checkout bin, wired in switch-shell.sh) feeds the real
script a private fake `xdg-terminal-exec` that answers `--print-id` with foot,
so upstream's own foot branch runs and wezterm stays the session terminal.
(3) ttfx draws `~/.config/omarchy/branding/screensaver.txt`, which upstream's
installer seeds from `logo.txt`; without it ttfx dies with "error reading
input". `dotfiles/omarchy/branding/screensaver.txt` now ships that seed
(customize it freely — `omarchy branding screensaver` edits the same file).

**Unlock rescales the desktop.** After every idle wake — which includes the
moment you unlock — the idle service runs `omarchy-system-wake` →
`omarchy-hyprland-monitor-clamshell`, whose `read_monitor_scale()` resolves the
laptop panel's scale from `~/.config/hypr/monitors.lua` (a file this repo must
never create — trap 1), then from
`~/.local/state/omarchy/toggles/hypr/internal-monitor-scale`, then falls back
to a **hard-coded scale 2**. Unseeded, the first unlock jumps eDP-1 to scale 2
(`~/.local/state/omarchy/monitor-scaling.log` records every change with the
caller's ancestry — good forensics). setup-omarchy.sh now seeds the state file
with the live scale; omarchy maintains it itself from then on.

**Bar menu icon (top-left).** Renders glyph `U+E900` from the `omarchy` font family
(`default/fonts/omarchy/omarchy.ttf` in the checkout) — unregistered, it shows
as a tofu box. setup-omarchy.sh now symlinks it into `~/.local/share/fonts/`
and runs `fc-cache`; the symlink tracks checkout updates. Restart the shell
after the first registration (Qt loads fonts at startup).

**Web apps** (`omarchy-launch-webapp`, used by the menu's web-app entries and
several binds). Upstream opens them in a chromium `--app=` window; it honors
the xdg default browser only when Chromium-family, else falls back to a
hard-coded `chromium.desktop`. With zen as the default browser and no chromium
installed, the Exec extraction is empty and uwsm-app is handed `--app=URL` as
the program (`error: path "--app=…" does not exist`).
`scripts/omarchy-shims/omarchy-launch-webapp` routes the non-Chromium-family
case to Brave nightly instead; zen stays the default browser everywhere else.

The shim dir reaches processes on two roads, and both matter:
switch-shell.sh prepends it to the shell process's PATH (menus, panels, idle),
and `shells/omarchy/hyprland.lua` re-declares `hl.env("PATH", …)` after
`require("default.hypr.omarchy")` so keybind-spawned processes get it too —
rebuilding envs.lua's `<checkout>/bin` prepend, which hl.env alone would lose.

## Deprecated-config shim

Hyprland 0.57 deprecates the `on_created_empty` workspace rule. Upstream's
`qconsole.lua` still uses it, so `dotfiles/hypr/shells/omarchy/hyprland.lua`
wraps `hl.workspace_rule`, strips the field and runs the command from a
`workspace.created` handler (`.is_empty`). Remove the shim once upstream
migrates; `hyprctl deprecated-config` should stay empty.

The shared entry point (`dotfiles/hypr/hyprland.lua`) likewise aliases
`hl.dsp.group.lock_active` to `group.lock` for all shells (caelestia and
glyph-rice upstream still use the old name).
