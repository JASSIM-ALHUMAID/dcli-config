# cykler shell — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: use
> `subagent-driven-development` (recommended) or `executing-plans` to implement
> this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> Work top to bottom, one task per commit. Every task ends with its gate green.
> Steps that say "expect failure" are the test-first half of the task — do not
> skip them, they prove the gate can fail.

**Goal:** `cykler` becomes the eleventh picker entry: `cykler01/cykler-caelestia`,
built and installed **user-level**, switchable against the existing caelestia
fork, each with its own settings.

**Spec:** `docs/superpowers/specs/2026-11-20-cykler-shell-design.md` — read it,
plus `docs/ARCHITECTURE.md` → "Adding a shell — checklist".

**Architecture:** the two shells are the same Quickshell config name
(`caelestia`) and read the same `~/.config/caelestia` + `~/.local/state/caelestia`.
Rather than duplicate that identity, `switch-shell.sh` retargets two symlinks
(`~/.config/quickshell/caelestia`, `~/.config/caelestia`) and sets the matching
plugin env per launch. cykler installs into its own prefix under
`~/.local/share/cykler-caelestia/`; nothing is written to `/usr` or `/etc`.

**Tech stack:** bash 5.3, CMake 3.19+/Ninja (Qt6 C++ plugin), Hyprland Lua
config, quickshell (provider owned by `modules/shells-quickshell-git.yaml`).

## Global constraints

- **No root.** No `sudo`, no `pkexec`, nothing under `/usr` or `/etc` written by
  any script in this plan. cykler's own `install.sh` / `update.sh` / `rebuild.sh`
  / `scripts/shell-update.sh` are never called.
- **One provider.** Never declare `quickshell` or `quickshell-git` in
  `modules/shell-cykler.yaml`.
- **Search before you define.** `scripts/lib/shell-common.sh` owns the variant
  table; `scripts/lib/hook-common.sh` owns `as_user` / `clone_checkout` /
  `ensure_symlink`; `scripts/setup-cykler.sh` owns the build. No second copies.
- **Every value has a home.** No bare sleeps/limits inline; name them where used.
- **Comments are why-comments only**, matching the surrounding files.
- **Commits:** conventional subject, no attribution trailers.

## Review Focus

The five ways this plan most plausibly bites a person, each pinned to the task
whose gate catches it:

1. **Switching to cykler before `setup-cykler.sh` ever ran.** The session must
   survive: refuse before the teardown, never kill the running shell for a
   variant that has no QML. — Task 1 (`variant_installed` gate).
2. **A real directory where the QML symlink belongs** (the fork's
   `devfiles/install-user.fish` or `scripts/sync-live.sh` writes through it).
   Nothing may be deleted; the directory is parked and the link restored. —
   Task 1 (re-park gate).
3. **The wrong plugin loaded**: cykler seeing `~/.local/lib/qt6/qml` picks up the
   fork's `Caelestia`/`M3Shapes` and dies with "not a type". — Task 2 (launch
   inherit-flag gate) and Task 3 (the seed rewrites `hypr-user.lua` and fails if
   the prefix is not there).
4. **Settings bleeding between variants** through the shared `~/.config/caelestia`,
   or a `sudo` postHook chain firing from a seeded `cli.json`. — Task 1 (both
   links asserted per variant) and Task 3 (seed list contains no `cli.json`).
5. **Updating while cykler is live**, so quickshell watches a half-written tree
   or a replaced `.so`. The stop must come before the install. — Task 4
   (static ordering check).

## Task 1 — variant swap in `shell-common.sh` (+ its gate)

**Files:** modify `scripts/lib/shell-common.sh`, `tests/smoke.sh`.

**Interfaces:**
- Produces: `variant_targets <name>` → `"<qml dir>|<config dir>"`, exit 1 for
  other shells; `variant_env <name>` → `"<QML2_IMPORT_PATH> <CAELESTIA_LIB_DIR>"`,
  exit 1 for other shells; `variant_installed <name>` → 0 when a variant's two
  dirs exist (always 0 for non-variant shells); `activate_shell_variant <name>`
  → retargets both links, parking a real directory, 0 on success.
- Also exports the path variables `CAELESTIA_QS_LINK`, `CAELESTIA_CONF_LINK`,
  `CAELESTIA_FORK_QML`, `CAELESTIA_FORK_CONF`, `CYKLER_PREFIX`, `CYKLER_QML`,
  `CYKLER_CONF` (used by `doctor.sh`).

- [ ] **Step 1 — write the failing gate.** In `tests/smoke.sh`, after the
`expect_current_shell "missing file" MISSING "none"` block and before the
`# ── registry:` banner, add a `# ── lib: caelestia / cykler variant swap` section.
It builds a fixture `HOME` (`$fixture_home/variant`) with: the fork config dir and
a marker file, cykler's `<prefix>/etc/xdg/quickshell/caelestia/shell.qml` and
config dir, and a **real directory** at `.config/quickshell/caelestia` containing
`marker` (`fork-install`). Then it sources `shell-common.sh` with `HOME` set and
asserts, one `ok`/`bad` pair each (six pairs, every message starting `variant:`):

| # | Action | Must hold |
|---|---|---|
| 1 | `activate_shell_variant caelestia` | the real dir is parked at `~/.local/share/caelestia-fork/quickshell/caelestia` with its marker intact; both `.config` links point at the fork pair |
| 2 | `activate_shell_variant cykler` | `.config/quickshell/caelestia` → `<prefix>/etc/xdg/quickshell/caelestia`, `.config/caelestia` → `~/.local/share/cykler-caelestia/config` |
| 3 | `activate_shell_variant dms` | returns success and leaves both links exactly as test 2 left them |
| 4 | replace the QML link with a real dir (marker `reinstalled`), then `activate_shell_variant cykler` | the parked fork dir is moved aside to `caelestia-fork/quickshell/caelestia.bak-*`, the new dir is parked at the main path with `reinstalled` intact, and the link points back at cykler's prefix — **nothing deleted** |
| 5 | `variant_targets cykler`, `variant_env cykler`, `variant_targets dms` | `<prefix>/…/caelestia\|<prefix>/…/config`; `<prefix>/lib/qt6/qml <prefix>/lib/caelestia`; the third command exits 1 |
| 6 | remove the prefix, then `variant_installed cykler` / `caelestia` / `dms` | cykler exits 1; caelestia and dms exit 0 |

Read `readlink -f` for the link assertions, and `grep -qx <marker> <file>` for the
parked markers.

- [ ] **Step 2 — run it, expect failure.**

```bash
bash tests/smoke.sh 2>&1 | grep 'variant:'
```

Expect six `bad "variant: ..."` lines (the functions do not exist yet).

- [ ] **Step 3 — implement.** Append to `scripts/lib/shell-common.sh`, after
`current_shell()`:

```bash
# ── caelestia / cykler: one identity, two installs ───────────────────────────
# cykler-caelestia is a sibling fork of caelestia-dots/shell: same Quickshell
# config name ("caelestia"), same Caelestia QML module, same ~/.config/caelestia
# and ~/.local/state/caelestia. Only one can be installed at a time, so the
# identity is SWAPPED, not duplicated — two links retargeted by switch-shell.sh.
# Every other shell leaves the pair exactly where it is.
CAELESTIA_QS_LINK="$HOME/.config/quickshell/caelestia"
CAELESTIA_CONF_LINK="$HOME/.config/caelestia"
CAELESTIA_FORK_QML="$HOME/.local/share/caelestia-fork/quickshell/caelestia"
CAELESTIA_FORK_CONF="$HOME/Projects/shell/real/caelestia-configs"
CYKLER_PREFIX="$HOME/.local/share/cykler-caelestia/prefix"
CYKLER_QML="$CYKLER_PREFIX/etc/xdg/quickshell/caelestia"
CYKLER_CONF="$HOME/.local/share/cykler-caelestia/config"

# variant_targets <name> — "<qml dir>|<config dir>" for a shell that shares the
# caelestia identity; returns 1 for every other shell.
variant_targets() {
    case "$1" in
    caelestia) echo "$CAELESTIA_FORK_QML|$CAELESTIA_FORK_CONF" ;;
    cykler) echo "$CYKLER_QML|$CYKLER_CONF" ;;
    *) return 1 ;;
    esac
}

# variant_env <name> — "<QML2_IMPORT_PATH> <CAELESTIA_LIB_DIR>" for the plugin
# that belongs to that variant. The fork's plugin lives in ~/.local/lib and its
# M3Shapes shadows the packaged one, so cykler must see only its own prefix.
variant_env() {
    case "$1" in
    caelestia) echo "$HOME/.local/lib/qt6/qml $HOME/.local/lib/caelestia" ;;
    cykler) echo "$CYKLER_PREFIX/lib/qt6/qml $CYKLER_PREFIX/lib/caelestia" ;;
    *) return 1 ;;
    esac
}

# variant_installed <name> — whether the variant's two directories exist. True
# for every shell that does not share the identity.
variant_installed() {
    local targets
    targets=$(variant_targets "$1") || return 0
    [ -d "${targets%%|*}" ] && [ -d "${targets#*|}" ]
}

# activate_shell_variant <name> — retarget the caelestia identity at <name>.
# No-op for every other shell. Called by switch-shell.sh (after the teardown,
# before the reload) and by setup-caelestia.sh / setup-cykler.sh.
activate_shell_variant() {
    local name="$1" targets qml conf aside
    targets=$(variant_targets "$name") || return 0
    qml=${targets%%|*}
    conf=${targets#*|}

    # The fork's own installers (devfiles/install-user.fish, scripts/sync-live.sh)
    # rm -rf the link and copy a real directory into its place. That directory is
    # the fork, freshly built: park it instead of deleting it, then re-link.
    if [ -d "$CAELESTIA_QS_LINK" ] && [ ! -L "$CAELESTIA_QS_LINK" ]; then
        if [ -e "$CAELESTIA_FORK_QML" ]; then
            aside="$CAELESTIA_FORK_QML.bak-$(date +%Y%m%d-%H%M%S)"
            echo "!! $CAELESTIA_QS_LINK is a real directory — previous copy parked at $aside" >&2
            mv "$CAELESTIA_FORK_QML" "$aside" || return 1
        else
            echo "!! $CAELESTIA_QS_LINK is a real directory — parking it at $CAELESTIA_FORK_QML" >&2
        fi
        mkdir -p "$(dirname "$CAELESTIA_FORK_QML")" || return 1
        mv "$CAELESTIA_QS_LINK" "$CAELESTIA_FORK_QML" || return 1
    fi

    if [ ! -d "$qml" ] || [ ! -d "$conf" ]; then
        echo "!! $name is not installed ($qml or $conf is missing) — run scripts/setup-$name.sh" >&2
        return 1
    fi
    if [ -L "$CAELESTIA_QS_LINK" ] && [ -L "$CAELESTIA_CONF_LINK" ] &&
        [ "$(readlink -f "$CAELESTIA_QS_LINK")" = "$(readlink -f "$qml")" ] &&
        [ "$(readlink -f "$CAELESTIA_CONF_LINK")" = "$(readlink -f "$conf")" ]; then
        echo ":: caelestia identity already on $name"
        return 0
    fi

    mkdir -p "$(dirname "$CAELESTIA_QS_LINK")" "$(dirname "$CAELESTIA_CONF_LINK")" || return 1
    ln -sfn "$qml" "$CAELESTIA_QS_LINK" || return 1
    ln -sfn "$conf" "$CAELESTIA_CONF_LINK" || return 1
    echo ":: caelestia identity -> $name"
}
```

- [ ] **Step 4 — run the gate, expect pass.**

```bash
bash tests/smoke.sh 2>&1 | grep -E 'variant:|FAIL'
```

All five `variant:` lines are `ok`; no `FAIL`.

- [ ] **Step 5 — commit.**

```bash
git add scripts/lib/shell-common.sh tests/smoke.sh
git commit -m "shell-common: swap the caelestia identity between the fork and cykler"
```

## Task 2 — registry, icon, picker, lifecycle (gate first)

**Files:** modify `dotfiles/hypr/shells/registry`,
`dotfiles/fuzzel/shell-picker.ini`, `scripts/switch-shell.sh`,
`tests/smoke.sh`; create `dotfiles/fuzzel/shell-icons/cykler.svg`.

**Interfaces:**
- Consumes: `variant_targets`, `variant_env`, `variant_installed`,
  `activate_shell_variant`, `CAELESTIA_QS_LINK`, `CAELESTIA_CONF_LINK` (Task 1).
- Produces: `MATCH_SPECS[cykler]`, `quit_cykler`, `launch_cykler`, and
  `launch_caelestia_variant <name> <inherit 0|1>` in `switch-shell.sh`.

- [ ] **Step 1 — write the failing gate.** In `tests/smoke.sh`:

```bash
EXPECTED_SHELLS="caelestia cykler ambxst dms noctalia end4 end4pc omarchy xenon glyph ryoku"
```

and change the success message `"registry: parses to 10 names in order"` to
`"registry: parses to 11 names in order"`.

Also append, right after the lifecycle loop (still inside the same gate):

```bash
# The two caelestia variants must never load each other's plugin: the fork's
# ~/.local/lib/qt6/qml holds its own Caelestia and M3Shapes, which shadow the
# packaged ones cykler needs. The 0/1 argument is the inherit flag.
if grep -qx 'launch_caelestia() { launch_caelestia_variant caelestia 1; }' "$SWITCH" &&
    grep -qx 'launch_cykler() { launch_caelestia_variant cykler 0; }' "$SWITCH"; then
    ok "lifecycle: cykler launches without inheriting the fork's plugin path"
else
    bad "lifecycle: cykler/caelestia launch inherit flags drifted"
fi
```

- [ ] **Step 2 — run it, expect failure.**

```bash
bash tests/smoke.sh 2>&1 | grep -E 'registry:|lifecycle:'
```

`registry: want '… cykler …', got '…'` fails, `lifecycle: cykler lacks …` fails,
and `lifecycle: cykler/caelestia launch inherit flags drifted` fails.
Everything else still passes.

- [ ] **Step 3 — registry record.** In `dotfiles/hypr/shells/registry`, immediately
after the `caelestia` record:

```
cykler|~/.local/share/caelestia/hypr/hyprland.lua|cykler.svg|caelestia's sibling fork, extras built in
```

Add above the record, as a comment in the file's own voice:

```
# cykler is the same Quickshell config name as caelestia (see the variant swap in
# scripts/lib/shell-common.sh), so it shares caelestia's Hyprland config; only
# one of the two is installed at a time.
```

- [ ] **Step 4 — icon.** Copy cykler's own mark:

```bash
cp /tmp/opencode/cykler-caelestia/assets/logo.svg dotfiles/fuzzel/shell-icons/cykler.svg
```

(If the checkout is gone: `git clone --depth 1 https://github.com/cykler01/cykler-caelestia /tmp/opencode/cykler-caelestia`.)

- [ ] **Step 5 — picker.** `dotfiles/fuzzel/shell-picker.ini`: `lines=10` → `lines=11`.

- [ ] **Step 6 — `switch-shell.sh`.** Four edits:

1. Header comment, first line: add `cykler` after `caelestia`:

```bash
# Switch between Hyprland shells: caelestia | cykler | ambxst | dms | noctalia | end4 | end4pc | omarchy | xenon | glyph | ryoku
```

2. In `MATCH_SPECS`, after the `[caelestia]` entry:

```bash
  # cykler runs as the same Quickshell config name as caelestia (see the variant
  # swap in lib/shell-common.sh): the same patterns match it, and only one of the
  # two can ever run.
  [cykler]='-f qs -c caelestia
-f caelestia shell
-f caelestia resizer'
```

3. After `quit_caelestia`:

```bash
# Same identity, same IPC verb — the CLI always talks to `qs -c caelestia`.
quit_cykler() { quit_caelestia; }
```

4. Replace `launch_caelestia` with the shared variant launcher:

```bash
# Both caelestia and cykler are the config "caelestia" but need their OWN plugin
# (the fork's has types the packaged one lacks; cykler's is built into its
# prefix and must not see the fork's M3Shapes). hypr-user.lua exports the same
# pair for a cold login — hyprland only applies `env` at startup, so a switch
# without a relogin needs it here.
#   <name> <inherit QML2_IMPORT_PATH: 0|1>
launch_caelestia_variant() {
  local qml lib
  read -r qml lib <<<"$(variant_env "$1")"
  [ "$2" = 1 ] && qml="$qml${QML2_IMPORT_PATH:+:$QML2_IMPORT_PATH}"
  QML2_IMPORT_PATH="$qml" CAELESTIA_LIB_DIR="$lib" caelestia shell -d &
  disown
}
launch_caelestia() { launch_caelestia_variant caelestia 1; }
launch_cykler() { launch_caelestia_variant cykler 0; }
```

- [ ] **Step 7 — switch over.** Two edits in the non-dry-run path.

After the `if [ "$DRY_RUN" = 1 ]; then print_plan; exit 0; fi` block and before
`# Snapshot the OUTGOING shell`:

```bash
# A shell that shares the caelestia identity (cykler) must be installed before
# anything is torn down, or the switch leaves the session with no shell.
variant_installed "$SHELL_NAME" || {
  echo "Error: $SHELL_NAME is not installed (run scripts/setup-$SHELL_NAME.sh)" >&2
  exit 1
}
```

After `kill_all_shells` and before the `printf … >"$ACTIVE"` line:

```bash
# Retarget the caelestia identity at the incoming shell before the reload, so
# hyprland.lua reads the incoming hypr-vars.lua/hypr-user.lua. No-op for every
# other shell. The teardown already ran: retargeting under a live quickshell
# would trip its config file watcher.
activate_shell_variant "$SHELL_NAME" || {
  echo "!! could not activate $SHELL_NAME — recover with: switch-shell.sh ${PREV_SHELL:-caelestia}" >&2
  exit 1
}
```

- [ ] **Step 8 — dry-run plan.** In `print_plan`, after the `echo "config: …"` line:

```bash
  if targets=$(variant_targets "$SHELL_NAME"); then
    echo "caelestia identity:"
    echo "  $CAELESTIA_QS_LINK -> ${targets%%|*}"
    echo "  $CAELESTIA_CONF_LINK -> ${targets#*|}"
    echo "  plugin: $(variant_env "$SHELL_NAME")"
  fi
```

- [ ] **Step 9 — run the gate, expect pass.**

```bash
bash tests/smoke.sh 2>&1 | grep -E 'registry:|lifecycle:|FAIL'
scripts/switch-shell.sh --dry-run cykler
```

The gate is green; the dry run prints the identity block, `launch_cykler`, and
touches nothing.

- [ ] **Step 10 — commit.**

```bash
git add dotfiles/hypr/shells/registry dotfiles/fuzzel/shell-icons/cykler.svg \
  dotfiles/fuzzel/shell-picker.ini scripts/switch-shell.sh tests/smoke.sh
git commit -m "shells: register cykler as a second caelestia variant"
```

## Task 3 — module + `setup-cykler.sh`

**Files:** create `modules/shell-cykler.yaml`, `scripts/setup-cykler.sh`;
modify `hosts/all-shells.yaml`, `.gitignore`, `scripts/setup-caelestia.sh`.

**Interfaces:**
- Consumes: `activate_shell_variant`, `variant_targets` (Task 1);
  `clone_checkout`, `as_user`, `ensure_symlink` (`lib/hook-common.sh`).
- Produces: the on-disk layout every later task reads —
  `~/.local/share/cykler-caelestia/{repo,prefix,config}`, and
  `<prefix>/etc/xdg/quickshell/caelestia/shell.qml`.

- [ ] **Step 1 — module.** `modules/shell-cykler.yaml`:

```yaml
description: cykler-caelestia (cykler01/cykler-caelestia) - second caelestia variant, built from source

# Required build deps from upstream's install-deps.sh (REQ_REPO), plus the AUR
# half that is not owned elsewhere. quickshell-git is deliberately NOT declared:
# the provider has exactly one owner, modules/shells-quickshell{,-git}.yaml.
# Optional feature groups we do not use (ocr, colour picker, calendar events)
# are deliberately absent; the ones below are what the shell assumes day to day.
packages:
  - cmake
  - ninja
  - python
  - taglib
  - qt6-shadertools
  - qt6-base
  - qt6-declarative
  - qt6-imageformats
  - qt6-multimedia
  - libqalculate
  - libpipewire
  - aubio
  - libcava
  - qt6-m3shapes-git            # AUR — the QML module the shell imports
  - caelestia-cli
  - ttf-material-symbols-variable
  - ttf-rubik-vf                # AUR
  - ttf-cascadia-code-nerd
  # Feature groups: screenshots, brightness, sensors & power, network, web,
  # desktop links, script shells.
  - grim
  - slurp
  - wl-clipboard
  - swappy
  - brightnessctl
  - ddcutil
  - lm_sensors
  - power-profiles-daemon
  - networkmanager
  - curl
  - jq
  - xdg-utils
  - libnotify
  - fish
  - bash

# Nothing under /usr or /etc is written: the build installs into a user prefix
# (see scripts/setup-cykler.sh). ~/.config/quickshell/caelestia and
# ~/.config/caelestia are links owned by switch-shell.sh (the variant swap in
# scripts/lib/shell-common.sh), so there is no `dotfiles:` entry here — a dcli
# dotfiles sync must not replace them.
post_install_hook: scripts/setup-cykler.sh
hook_behavior: once
```

- [ ] **Step 2 — setup hook.** `scripts/setup-cykler.sh`:

```bash
#!/bin/bash
# Bootstrap cykler-caelestia — cykler01/cykler-caelestia, a sibling fork of
# caelestia-dots/shell that runs as the SAME Quickshell config name as the
# caelestia fork ("caelestia"). Only one of the two is installed at a time;
# scripts/lib/shell-common.sh:activate_shell_variant swaps the identity.
#
# Layout this script produces (all user-level — no sudo, nothing in /usr or /etc):
#   ~/.local/share/cykler-caelestia/repo    — upstream checkout (branch main)
#   ~/.local/share/cykler-caelestia/prefix  — cmake install prefix
#     etc/xdg/quickshell/caelestia          — the QML config
#     lib/qt6/qml/Caelestia                 — the built plugin
#     lib/caelestia                         — the CLI's lib dir
#   ~/.local/share/cykler-caelestia/config  — cykler's own settings dir
#
# Never run cykler's install.sh / update.sh / rebuild.sh / shell-update.sh: they
# configure prefix=/ and install through pkexec. Updates go through
# scripts/update-cykler.sh, which re-runs this script.
#
# Safe to re-run: the clone is skipped when present, the build is incremental,
# and the settings seed only fills files that are absent.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1
# shell-common derives every path from HOME, and dcli hooks may run as root.
HOME="$REAL_HOME"
export HOME
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

REPO_URL="https://github.com/cykler01/cykler-caelestia.git"
REPO_BRANCH="main"
BASE_DIR="$HOME/.local/share/cykler-caelestia"
REPO_DIR="$BASE_DIR/repo"
PREFIX="$BASE_DIR/prefix"
CONF_DIR="$BASE_DIR/config"
FORK_CONF="$HOME/Projects/shell/real/caelestia-configs"
# The checkout carries no release tags (it is a rolling fork) and CMake aborts
# without -DVERSION when `git describe` finds none.
UNTAGGED_VERSION="0.0.0-cykler"

# ── Build + install ─────────────────────────────────────────────────────────
build_and_install() {
    local version
    if version=$(as_user git -C "$REPO_DIR" describe --tags --abbrev=0 2>/dev/null); then
        :
    else
        version="$UNTAGGED_VERSION"
    fi
    # Always pass the prefix: a build dir configured for /usr/local (a stray
    # `cmake -B build`, or cykler's own rebuild.sh) installs where nothing loads
    # it, and CMake would happily reuse that cache.
    as_user cmake -S "$REPO_DIR" -B "$REPO_DIR/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DVERSION="$version" || return 1
    as_user cmake --build "$REPO_DIR/build" || return 1
    as_user cmake --install "$REPO_DIR/build" || return 1
}

# ── Settings seed ───────────────────────────────────────────────────────────
# Each variant keeps its own ~/.config/caelestia, so shell.json and friends are
# per shell. hypr-vars.lua is the user's own numbers; hypr-user.lua carries
# binds/input/env and is seeded with the env block rewritten (below). shell.json
# and shell-tokens.json are NOT seeded: the two forks serialise their own schema
# over the whole file, so a shared seed would be silently reset on every switch.
seed_settings() {
    local f
    as_user mkdir -p "$CONF_DIR"
    if [ ! -e "$CONF_DIR/hypr-vars.lua" ] && [ -f "$FORK_CONF/hypr-vars.lua" ]; then
        as_user cp "$FORK_CONF/hypr-vars.lua" "$CONF_DIR/hypr-vars.lua"
        echo ":: Seeded hypr-vars.lua from the caelestia fork"
    fi
    if [ ! -e "$CONF_DIR/hypr-user.lua" ] && [ -f "$FORK_CONF/hypr-user.lua" ]; then
        as_user cp "$FORK_CONF/hypr-user.lua" "$CONF_DIR/hypr-user.lua"
        echo ":: Seeded hypr-user.lua from the caelestia fork"
    fi
    if [ ! -e "$CONF_DIR/hypr-user.lua" ]; then
        # No fork to seed from: the caelestia dots create an EMPTY hypr-user.lua
        # when absent, which would leave a cold login on the session-wide plugin
        # path (environment.d/50-caelestia-qml.conf points at the fork's).
        as_user tee "$CONF_DIR/hypr-user.lua" >/dev/null <<EOF
hl.config({
	env = {
		{ "QML2_IMPORT_PATH", "$PREFIX/lib/qt6/qml" },
		{ "CAELESTIA_LIB_DIR", "$PREFIX/lib/caelestia" },
	},
})
EOF
        echo ":: Wrote a minimal hypr-user.lua for cykler"
    fi
    # At login nothing runs switch-shell.sh: execs.lua starts the shell through
    # PATH with the compositor's env, which hypr-user.lua sets. Point it at
    # cykler's prefix — the fork's ~/.local/lib would load the fork's plugin.
    if grep -q 'os\.getenv("HOME") \.\. "/\.local/lib/qt6/qml"' "$CONF_DIR/hypr-user.lua"; then
        as_user sed -i -E \
            -e "s|os\.getenv\(\"HOME\"\) \.\. \"[^\"]*/qt6/qml\"|\"$PREFIX/lib/qt6/qml\"|" \
            -e "s|os\.getenv\(\"HOME\"\) \.\. \"[^\"]*/caelestia\"|\"$PREFIX/lib/caelestia\"|" \
            "$CONF_DIR/hypr-user.lua"
    fi
    grep -q "$PREFIX/lib/qt6/qml" "$CONF_DIR/hypr-user.lua" || {
        echo "!! $CONF_DIR/hypr-user.lua does not point QML2_IMPORT_PATH at $PREFIX" >&2
        echo "!! fix it by hand; cykler will otherwise load the fork's plugin" >&2
        return 1
    }
}

# ── Run ─────────────────────────────────────────────────────────────────────
# dcli hooks may run as root, and the two links belong to the user, so the swap
# goes through as_user (switch-shell.sh and doctor.sh call it directly).
activate_variant() {
    as_user env HOME="$REAL_HOME" bash -c \
        '. "$1/lib/shell-common.sh" && activate_shell_variant "$2"' _ "$SCRIPT_DIR" "$1"
}

clone_checkout "$REPO_DIR" "$REPO_URL" "$REPO_BRANCH" "cykler-caelestia" || exit 1
build_and_install || exit 1
seed_settings || exit 1

# Park the fork's real QML directory (first run) and point the identity at the
# shell that is active right now, so the running session keeps what it booted.
# activate_shell_variant also re-parks a real directory left by the fork's own
# installers.
if [ "$(current_shell)" = cykler ]; then
    activate_variant cykler || exit 1
else
    activate_variant caelestia || exit 1
fi

# cykler's Keybinds page reads the defaults from ~/.config/hypr/variables.lua;
# this repo has no such file (the copy lives in the caelestia-dots clone). The
# page degrades to "unavailable" without it, so a missing source is a warning,
# not a failure. ~/.config/hypr is a symlink into dotfiles/hypr — the link is
# gitignored, like ryoku's user.lua/gpu.lua.
VARIABLES_SRC="$HOME/.local/share/caelestia/hypr/variables.lua"
if [ -f "$VARIABLES_SRC" ]; then
    ensure_symlink "$VARIABLES_SRC" "$HOME/.config/hypr/variables.lua" refuse || exit 1
else
    echo "!! $VARIABLES_SRC missing — cykler's Keybinds page will show no defaults" >&2
fi

echo ":: cykler-caelestia ready — switch with: scripts/switch-shell.sh cykler"
```

- [ ] **Step 3 — `.gitignore`.** Append:

```
# cykler's Keybinds page reads hypr/variables.lua; setup-cykler.sh links the
# caelestia-dots copy through the ~/.config/hypr symlink. Machine-specific.
dotfiles/hypr/variables.lua
```

- [ ] **Step 4 — host.** `hosts/all-shells.yaml`, after `- caelestia`:

```yaml
- shell-cykler
```

- [ ] **Step 5 — protect the fork's installer.** `scripts/setup-caelestia.sh` writes
through `~/.config/quickshell/caelestia`; while cykler is active that link points
into cykler's prefix, so the installer would overwrite cykler's QML. Three edits:

1. After sourcing `lib/hook-common.sh`, add the user-level swap wrapper. It
   re-sources `shell-common.sh` under `as_user` with the real user's HOME, because
   dcli hooks may run as root and the links belong to the user:

```bash
# SCRIPT_DIR must come first (same expression the script already uses inline).
SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
activate_variant() {
    as_user env HOME="$REAL_HOME" bash -c \
        '. "$1/lib/shell-common.sh" && activate_shell_variant "$2"' _ "$SCRIPT_DIR" "$1"
}
```

2. Before the "Already fully set up?" block, detach the identity from the other
   variant and point it at the fork:

```bash
# cykler shares this shell's Quickshell config name. If the link points at it,
# swap back BEFORE the checks below read $QS_CONF and before the installer writes
# through it — otherwise the fork's QML lands in cykler's prefix.
if [ -L "$QS_CONF" ] && [ "$(readlink -f "$QS_CONF")" != "$(readlink -f "$CAELESTIA_FORK_QML")" ]; then
    echo ":: Detaching $QS_CONF from the other caelestia variant"
    activate_variant caelestia || exit 1
fi
```

(`activate_shell_variant` parks a real directory and re-links; never `rm` by hand.
A real directory at `$QS_CONF` needs nothing here — the installer writes into it
and the post-install call below parks it.)

3. After the build/install block (after the `else … skipping build` branch) and
   before `ensure_symlink … "$CAEL_CONF"`:

```bash
# Park the freshly installed QML directory and re-link the identity; a no-op
# when the installer wrote into the parked fork dir it was already pointed at.
activate_variant caelestia || exit 1
```

- [ ] **Step 6 — parse + lint.**

```bash
bash -n scripts/setup-cykler.sh
shellcheck scripts/setup-cykler.sh
# The two forks serialise different schemas over the whole file, so these two
# must never be seeded (a shared seed would be reset on every switch), and the
# fork's cli.json carries a `sudo` postHook chain that would half-run here.
if grep -nE 'cp .*(shell\.json|shell-tokens\.json|cli\.json)' scripts/setup-cykler.sh; then
    echo "!! a shared-schema file is being seeded" && exit 1
fi
bash tests/smoke.sh 2>&1 | grep -E 'FAIL|drift'
```

- [ ] **Step 7 — commit.**

```bash
git add modules/shell-cykler.yaml scripts/setup-cykler.sh scripts/setup-caelestia.sh \
  .gitignore hosts/all-shells.yaml
git commit -m "cykler: user-level build module and setup hook"
```

## Task 4 — update path + doctor

**Files:** create `scripts/update-cykler.sh`; modify `scripts/update-shells.sh`,
`scripts/doctor.sh`.

**Interfaces:**
- Consumes: `scripts/setup-cykler.sh` (the one build definition), the Task 1 path
  variables, `require_checkout` / `fast_forward_pull` (`lib/hook-common.sh`).

- [ ] **Step 1 — updater.** `scripts/update-cykler.sh`:

```bash
#!/bin/bash
# Update cykler-caelestia: fast-forward the checkout, then rebuild and reinstall
# into the user-level prefix by re-running setup-cykler.sh (the one build
# definition). Never runs cykler's own update.sh / rebuild.sh / shell-update.sh:
# they configure prefix=/ and install through pkexec.
#
# While cykler is the active shell it is stopped first — cmake --install rewrites
# the live QML tree and the plugin .so in place, and quickshell's file watcher
# would reload a half-updated config — then relaunched through switch-shell.sh.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1
# shell-common derives every path from HOME, and dcli hooks may run as root.
HOME="$REAL_HOME"
export HOME
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

REPO_DIR="$HOME/.local/share/cykler-caelestia/repo"
# quickshell exits well inside this; the build must not start on a live tree.
QUIT_POLL_ITERS=50
QUIT_POLL_INTERVAL=0.1

require_checkout "$REPO_DIR" cykler-caelestia setup-cykler.sh || exit 1

echo ":: Updating cykler-caelestia (main branch)"
fast_forward_pull "$REPO_DIR"

was_active=0
if [ "$(current_shell)" = cykler ]; then
    was_active=1
    echo ":: cykler is active — stopping it for the install"
    # The same verb as switch-shell.sh:quit_caelestia; the CLI owns teardown.
    qs -c caelestia kill 2>/dev/null || true
    i=0
    while [ "$i" -lt "$QUIT_POLL_ITERS" ] && pgrep -A -f "qs -c caelestia" >/dev/null 2>&1; do
        sleep "$QUIT_POLL_INTERVAL"
        i=$((i + 1))
    done
fi

bash "$SCRIPT_DIR/setup-cykler.sh" || exit 1

if [ "$was_active" = 1 ]; then
    bash "$SCRIPT_DIR/switch-shell.sh" cykler
else
    echo ":: cykler-caelestia updated — switch with: scripts/switch-shell.sh cykler"
fi
```

- [ ] **Step 2 — `update-shells.sh`.** In `CHECKOUT_RECORDS`, after the `ryoku` entry:

```bash
    "cykler|$REAL_HOME/.local/share/cykler-caelestia/repo|update-cykler.sh"
```

- [ ] **Step 3 — `doctor.sh`.** Add to `CHECKOUTS`, after `ryoku`:

```bash
    "$HOME/.local/share/cykler-caelestia/repo|cykler-caelestia"
```

Add `quickshell/caelestia` to `SHELL_LINKS` (it is a symlink once the variant swap
is in place; `check_shell_links` already asserts `~/.config/caelestia`):

```bash
SHELL_LINKS=(caelestia quickshell/caelestia quickshell/ii quickshell/end4-pC quickshell/xenon
    quickshell/glyph quickshell/rice quickshell/shell quickshell/hub quickshell/ryostore
    matugen matugen-end4)
```

Add the check function after `check_shell_links`:

```bash
# ── caelestia / cykler variant ───────────────────────────────────────────────
# Both are the Quickshell config "caelestia": one identity, swapped by
# switch-shell.sh (lib/shell-common.sh:activate_shell_variant). The link must be
# a symlink and must match active.conf, or the next login starts the wrong shell.
check_caelestia_variant() {
    local cur target want
    cur=$(current_shell) || return
    if [ -e "$CAELESTIA_QS_LINK" ] && [ ! -L "$CAELESTIA_QS_LINK" ]; then
        fail "$CAELESTIA_QS_LINK is a real directory, not the variant symlink (a fork installer wrote through it — run scripts/setup-cykler.sh or switch-shell.sh caelestia)"
        return
    fi
    if [ ! -L "$CAELESTIA_QS_LINK" ]; then
        fail "$CAELESTIA_QS_LINK is missing (run scripts/setup-caelestia.sh)"
        return
    fi
    target=$(readlink -f "$CAELESTIA_QS_LINK")
    case "$cur" in
    caelestia) want=$(readlink -f "$CAELESTIA_FORK_QML") ;;
    cykler) want=$(readlink -f "$CYKLER_QML") ;;
    *) want="" ;;
    esac
    if [ -n "$want" ] && [ "$target" != "$want" ]; then
        fail "caelestia identity points at $target but active shell is $cur"
    else
        ok "caelestia identity -> $target"
    fi
    # An install from cykler's own installer (or the old caelestia-shell package)
    # is inert: quickshell reads XDG_CONFIG_HOME first. Flag it, do not remove it.
    if [ -f /etc/xdg/quickshell/caelestia/shell.qml ]; then
        warn "/etc/xdg/quickshell/caelestia is shadowed by the user-level QML (inert; no package owns it)"
    fi
}
```

Add `check_caelestia_variant` to the call list, before `check_checkouts`.

- [ ] **Step 4 — parse + lint + run.**

```bash
bash -n scripts/update-cykler.sh
shellcheck scripts/update-cykler.sh scripts/doctor.sh scripts/update-shells.sh
# The stop must precede the install: cmake rewrites the live QML tree and the
# plugin .so, and a running quickshell reloads half-updated files.
stop_line=$(grep -n 'qs -c caelestia kill' scripts/update-cykler.sh | cut -d: -f1)
install_line=$(grep -n 'setup-cykler.sh" || exit' scripts/update-cykler.sh | cut -d: -f1)
[ -n "$stop_line" ] && [ -n "$install_line" ] && [ "$stop_line" -lt "$install_line" ] &&
    echo "ok: update stops the shell before installing" || { echo "!! stop/install order"; exit 1; }
bash tests/smoke.sh 2>&1 | grep -E 'FAIL'
scripts/doctor.sh | grep -E 'cykler|caelestia identity'
```

`doctor.sh` will FAIL `caelestia identity` and the `quickshell/caelestia` link
check while the fork's real QML dir is still in place — that is the pre-migration
state Task 8 fixes. No other check may fail.

- [ ] **Step 5 — commit.**

```bash
git add scripts/update-cykler.sh scripts/update-shells.sh scripts/doctor.sh
git commit -m "cykler: update script, checkout record and doctor checks"
```

## Task 5 — theming layers (wallpaper, palette, SDDM, terminal upstream)

**Files:** modify `scripts/lib/wallpaper.sh`, `scripts/lib/palette.sh`,
`scripts/render-sddm-theme.sh`, `scripts/lib/terminal-theme.sh`.

No new gate: `tests/smoke.sh` already asserts a `WALLPAPER_SOURCES` record per
registry shell and renders every `LOOK_TABLE` shell. Run it after the edits.

- [ ] **Step 1 — wallpaper.** In `WALLPAPER_SOURCES`, after the `caelestia` record:

```bash
    # cykler shares caelestia's state dir: the packaged CLI writes the path
    # whichever variant set it last.
    "cykler|text|.local/state/caelestia/wallpaper/path.txt|"
```

- [ ] **Step 2 — palette.** In `PALETTE_SOURCES`, after the `caelestia` record:

```bash
    "cykler|.local/state/caelestia/scheme.json|$JQ_CAELESTIA"
```

- [ ] **Step 3 — SDDM.** In `LOOK_TABLE`, after the `caelestia` row:

```bash
    "cykler|card|Rubik|20|28"
```

Comment above the row:

```bash
    # cykler does not ship the fork's templates/, so it never rewrites
    # state/caelestia/theme/sddm-theme.conf — `locklike` would show the fork's
    # last render. `card` renders from cykler's own palette instead.
```

- [ ] **Step 4 — terminal upstream.** In `UPSTREAM_STARSHIP` and `UPSTREAM_FASTFETCH`,
after `caelestia`:

```bash
  [cykler]="$HOME/.local/share/caelestia/starship.toml"
  [cykler]="$HOME/.local/share/caelestia/fastfetch"
```

- [ ] **Step 5 — GRUB and theme state: no change.** `render-grub-theme.sh`'s
`STYLE_OF` falls back to `DEFAULT_STYLE` (`material`) for a shell it does not
list, so every new registry record already renders without touching that file —
cykler wants `material`, so it stays unlisted. `shell-theme-state.sh` snapshots per
registry name and cykler writes the same shared GTK/Qt surface caelestia does, so
its snapshots work unchanged. Confirm both by reading, then note it in
`docs/shells/cykler.md` (Task 7).

- [ ] **Step 6 — verify.**

```bash
bash tests/smoke.sh 2>&1 | grep -E 'wallpaper:|terminal:|sddm|FAIL'
scripts/render-sddm-theme.sh --dry-run cykler 2>&1 | tail -5 || true
```

- [ ] **Step 7 — commit.**

```bash
git add scripts/lib/wallpaper.sh scripts/lib/palette.sh scripts/render-sddm-theme.sh scripts/lib/terminal-theme.sh
git commit -m "cykler: wallpaper, palette, SDDM and terminal sources"
```

## Task 6 — alt-v2 / alt-v3 terminal layers

**Files:** create `dotfiles/terminal/_alt-v2/cykler/{starship.toml,fastfetch/{config.jsonc,logo.png}}`
and `dotfiles/terminal/_alt-v3/cykler/fastfetch/{config.jsonc,logo.txt}`.

`tests/smoke.sh` already fails without these (`no alt-v2 source`, `alt-v3 out of
step`). Run it first to see the failure.

- [ ] **Step 1 — start from the sibling.** Copy caelestia's pair as the skeleton, then
make it cykler's:

```bash
mkdir -p dotfiles/terminal/_alt-v2/cykler/fastfetch dotfiles/terminal/_alt-v3/cykler/fastfetch
cp dotfiles/terminal/_alt-v2/caelestia/starship.toml dotfiles/terminal/_alt-v2/cykler/starship.toml
cp dotfiles/terminal/_alt-v2/caelestia/fastfetch/config.jsonc dotfiles/terminal/_alt-v2/cykler/fastfetch/config.jsonc
```

- [ ] **Step 2 — logo.png.** Square-pad cykler's mark to 640×640 on transparency
(the same size every other shell uses):

```bash
rsvg-convert -w 640 -h 640 dotfiles/fuzzel/shell-icons/cykler.svg -o /tmp/opencode/cykler-mark.png
magick /tmp/opencode/cykler-mark.png -background none -gravity center -extent 640x640 \
    dotfiles/terminal/_alt-v2/cykler/fastfetch/logo.png
identify dotfiles/terminal/_alt-v2/cykler/fastfetch/logo.png   # PNG 640x640
```

- [ ] **Step 3 — alt-v3 logo.** Generate the half-block pixel edition with the repo's
authoring tool, then copy the v2 config and swap the logo block:

```bash
python3 scripts/make-terminal-logo.py dotfiles/terminal/_alt-v2/cykler/fastfetch/logo.png \
    dotfiles/terminal/_alt-v3/cykler/fastfetch/logo.txt 28
cp dotfiles/terminal/_alt-v2/cykler/fastfetch/config.jsonc \
    dotfiles/terminal/_alt-v3/cykler/fastfetch/config.jsonc
```

Then in the v3 `config.jsonc`, change the logo block to the text logo exactly as
the other shells' v3 configs do:

```jsonc
  "logo": {
    "type": "file",
    "source": "~/.config/fastfetch/logo.txt",
    "width": 28,
    "height": 14,
    "padding": { "top": 0, "left": 2, "right": 3 }
  },
```

(Keep the file otherwise identical to v2 — smoke diffs them with `.logo`
removed.)

- [ ] **Step 4 — make it cykler's, not caelestia's.** Edit both files so the identity
is cykler's:

- fastfetch title module: `cykler` in place of `CAELESTIA`, and the subtitle
  line names the sibling fork (`the extras fork`, or the builder's wording).
- the rule line under the title: use the safe glyph set
  (`● ○ ■ □ ◆ ◇ ▪ ▫ ▬ ▭ ━ ╌ · ▰ ▱`), no `█▒░`.
- `starship.toml`: the identity segment reads `cykler`, the character keeps a
  distinct mark from caelestia's capsule (a notch — `⌁`, `◤`, or `▰`).
- **No unfilled `{{token}}`**: only the palette keys in
  `scripts/lib/palette.sh` (`background surface surfaceContainer surfaceVariant
  text primary onPrimary secondary tertiary error outline`, each also as
  `.rgb`).

- [ ] **Step 5 — verify.**

```bash
bash tests/smoke.sh 2>&1 | grep -E 'terminal:|FAIL'
scripts/apply-terminal-theme.sh --dry-run --alt-v2 cykler
scripts/apply-terminal-theme.sh --dry-run --alt-v3 cykler
scripts/preview-terminal-themes.sh --variant alt-v2 cykler
```

The render checks pass, the dry run points both links at the alt-v2/alt-v3 render
tree, and the preview prints the greeting and prompt with the fixture palette.

- [ ] **Step 6 — commit.**

```bash
git add dotfiles/terminal/_alt-v2/cykler dotfiles/terminal/_alt-v3/cykler
git commit -m "terminal: cykler alt-v2 and alt-v3 greetings"
```

## Task 7 — docs

**Files:** create `docs/shells/cykler.md`; modify `docs/shells/README.md`,
`README.md`, `docs/ARCHITECTURE.md`, `docs/shells/atlas.html`.

- [ ] **Step 1 — `docs/shells/cykler.md`.** Follow `docs/shells/xenon.md`'s shape.
It must state:

- **What it is:** `cykler01/cykler-caelestia`, a sibling fork of
  `caelestia-dots/shell`, run as the Quickshell config `caelestia`.
- **Layout table:** checkout, prefix, QML, plugin, settings dir, the two links.
- **The swap:** one identity, two installs; `switch-shell.sh` retargets
  `~/.config/quickshell/caelestia` and `~/.config/caelestia`; the fork's real QML
  dir is parked at `~/.local/share/caelestia-fork/quickshell/caelestia`.
- **Per-shell settings:** `shell.json`, `shell-tokens.json`, `hypr-vars.lua`,
  `hypr-user.lua` are each shell's own (the two forks serialise their own schema
  over the whole file, so sharing would reset the other on every switch).
- **Cold login:** `hypr-user.lua` carries the plugin env, rewritten to cykler's
  prefix by the setup hook.
- **Update:** `scripts/update-cykler.sh` / `scripts/update-shells.sh cykler`;
  the in-shell Nexus → Updates page is **not** the update path (it runs
  `<services.repoPath>/scripts/shell-update.sh` under pkexec, and `repoPath`
  defaults to `~/Documents/Github/cykler-caelestia`, not this checkout).
- **Traps:** never run `install.sh` / `update.sh` / `rebuild.sh` /
  `shell-update.sh`; never run `caelestia install|update` (it would `place_dir`
  over `~/.config/hypr`, which is a symlink into this repo); the fork's
  `devfiles/install-user.fish` and `scripts/sync-live.sh` write through the QML
  link — `activate_shell_variant` re-parks a real directory, and `doctor.sh`
  fails while the link is not a symlink; `caelestia shell -r` from a terminal
  opened under the other variant inherits that variant's plugin path, so restart
  with `switch-shell.sh <name>`.
- **Keybinds page:** reads defaults from `~/.config/hypr/variables.lua`, which
  the setup hook links from the caelestia-dots clone (gitignored).

- [ ] **Step 2 — `docs/shells/README.md`.** "Ten graphical shells" → "Eleven". Launch
table, after caelestia:

```markdown
| [cykler](cykler.md) | `caelestia shell -d` | Sibling fork of caelestia-dots/shell; same config name, swapped by `switch-shell.sh`. User-level build. |
```

"Every setup hook clones MY fork, never upstream" table, after caelestia:

```markdown
| cykler | `cykler01/cykler-caelestia` | `main` | none — tracked directly |
```

- [ ] **Step 3 — root `README.md`.** "ten switchable desktop" → "eleven switchable
desktop". Shell table, after the caelestia row:

```markdown
| **cykler** | `caelestia shell -d` (same config name) | caelestia's `~/.local/share/caelestia/hypr/hyprland.lua` | `~/.config/caelestia` (swapped with caelestia's) | `cykler01/cykler-caelestia` branch `main`, tracked directly |
```

Add one sentence under the table: cykler and caelestia are the same Quickshell
config name, so only one is installed at a time and the two links are swapped by
`switch-shell.sh` (`docs/shells/cykler.md`).

- [ ] **Step 4 — `docs/ARCHITECTURE.md`.** "Ten shells" → "Eleven shells". In the
path table add:

```markdown
| `~/.local/share/cykler-caelestia/{repo,prefix,config}` | cykler's checkout, user-level install prefix, and its own settings dir | cykler |
| `~/.local/share/caelestia-fork/quickshell/caelestia` | the caelestia fork's QML, parked while cykler is active | caelestia |
```

Add a packaging bullet: cykler is built from source into a **user** prefix; the
module declares only packages, and `scripts/setup-cykler.sh` is the one build
definition (`update-cykler.sh` re-runs it).

Add a note under "Adding a shell" or "Where everything lives": caelestia and
cykler share one identity; `lib/shell-common.sh:activate_shell_variant` owns the
swap and the re-parking of a real QML directory.

- [ ] **Step 5 — `docs/shells/atlas.html`.** Four edits: "Ten Hyprland desktop
shells" → "Eleven"; the nav link list gains `<a href="#cykler">cykler</a>` after
caelestia; a summary-table row; a `<section class="shell" id="cykler">` after the
caelestia section, using the same `<dl class="paths">` keys (`Source`, `Installed
QML`, `C++ plugin`, `Config`, `Hyprland`, `Update`) with the values from
`cykler.md`, and a `<ul class="notes">` carrying the two traps (never run its
installer/updater; the identity is swapped, so only one is installed at a time).

- [ ] **Step 6 — docs build.**

```bash
node devfiles/tools/build-docs.mjs
bash tests/smoke.sh 2>&1 | grep -E 'FAIL'
```

- [ ] **Step 7 — commit.**

```bash
git add docs/shells/cykler.md docs/shells/README.md docs/shells/atlas.html README.md docs/ARCHITECTURE.md
git commit -m "docs: cykler shell page and index rows"
```

## Task 8 — install for real and verify

No new files. This is the integration pass; it is the only task that changes the
live machine.

- [ ] **Step 1 — run the hook.** Either through dcli or directly (same script):

```bash
bash scripts/setup-cykler.sh
```

Expect: clone, full Qt build (~5–10 min, ~1.5 GB under the checkout's `build/`),
install into `~/.local/share/cykler-caelestia/prefix`, the fork's QML dir parked,
both links on the fork (the active shell is `caelestia`), and
`~/.config/hypr/variables.lua` linked.

- [ ] **Step 2 — check the layout.**

```bash
readlink -f ~/.config/quickshell/caelestia ~/.config/caelestia
ls ~/.local/share/caelestia-fork/quickshell/caelestia/shell.qml
ls ~/.local/share/cykler-caelestia/prefix/etc/xdg/quickshell/caelestia/shell.qml
ls ~/.local/share/cykler-caelestia/prefix/lib/qt6/qml/Caelestia
scripts/doctor.sh | grep -E 'caelestia identity|cykler'
```

- [ ] **Step 3 — Hyprland config still verifies** (the registry record points at the
shared caelestia config):

```bash
DCLI_HYPRMOD_SHELL=cykler Hyprland --verify-config -c ~/.config/hypr/hyprland.lua
DCLI_HYPRMOD_SHELL=caelestia Hyprland --verify-config -c ~/.config/hypr/hyprland.lua
```

Both print `config ok`.

- [ ] **Step 4 — switch to cykler and back.**

```bash
scripts/switch-shell.sh --dry-run cykler     # plan only
scripts/switch-shell.sh cykler
```

Expect: the desktop restarts into cykler (its own defaults, since its
`shell.json` is fresh), the wallpaper/palette/SDDM/terminal layers render for
`cykler`, and `readlink -f ~/.config/caelestia` is
`~/.local/share/cykler-caelestia/config`. Confirm the shell actually started:

```bash
pgrep -A -f 'qs -c caelestia'
cat ~/.local/state/dcli/*.log 2>/dev/null | tail -20
```

Then:

```bash
scripts/switch-shell.sh caelestia
```

The fork comes back with its own settings intact (`shell.json` unchanged, its
wallpaper still set).

- [ ] **Step 5 — full gate.**

```bash
bash tests/smoke.sh
scripts/doctor.sh
```

Both clean (`doctor: healthy`). If `doctor` reports the shadowed
`/etc/xdg/quickshell/caelestia`, that is the expected warning, not a failure.

- [ ] **Step 6 — commit any fallout** (docs corrections discovered while running), then
finish the branch with the repo's usual flow.
