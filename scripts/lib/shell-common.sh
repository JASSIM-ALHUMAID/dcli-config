#!/bin/bash
# Shared shell registry + active.conf parser. Sourced by switch-shell.sh,
# edit-hypr.sh, switch-quickshell.sh, doctor.sh, and fixture-tested by
# tests/smoke.sh — one home for the things that used to exist as per-script
# copies and drifted silently (devfiles/doc/violations.md #2/#3).
# Sourcing fails (non-zero, empty KNOWN) when the registry is unusable — callers
# must `|| exit 1`.

# ── Registry ─────────────────────────────────────────────────────────────────
# The shell list lives in ONE data file, dotfiles/hypr/shells/registry, shared
# with hyprland.lua (the Lua runtime). Records are name|config|icon|blurb in
# picker order; the file header documents each field and the omarchy .png
# exception. It is resolved from this library's own real path (repo-relative),
# not via ~/.config/hypr, so fixtures and a not-yet-linked checkout work too;
# SHELL_REGISTRY overrides it for tests.
SHELL_COMMON_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
SHELL_REGISTRY="${SHELL_REGISTRY:-$SHELL_COMMON_DIR/../../dotfiles/hypr/shells/registry}"
REGISTRY_FIELDS=4

HYPR_DIR="$HOME/.config/hypr"
SHELLS_DIR="$HYPR_DIR/shells"
ACTIVE="$SHELLS_DIR/active.conf"

SHELL_RECORDS=()
KNOWN=()

# Fills SHELL_RECORDS/KNOWN. On a missing, unreadable, empty or malformed file
# it leaves both EMPTY and returns non-zero: a half-parsed list would let
# switch-shell.sh tear down a shell it then cannot start.
load_registry() {
    SHELL_RECORDS=()
    KNOWN=()
    [ -r "$SHELL_REGISTRY" ] || {
        echo "shell-common.sh: shell registry not readable: $SHELL_REGISTRY" >&2
        return 1
    }
    local line fields
    while IFS= read -r line; do
        case "$line" in '' | '#'*) continue ;; esac
        fields=$(tr -cd '|' <<<"$line")
        if [ "${#fields}" -ne $((REGISTRY_FIELDS - 1)) ]; then
            echo "shell-common.sh: malformed registry record (want $REGISTRY_FIELDS fields): $line" >&2
            SHELL_RECORDS=()
            KNOWN=()
            return 1
        fi
        SHELL_RECORDS+=("$line")
        KNOWN+=("${line%%|*}")
    done <"$SHELL_REGISTRY"
    [ "${#KNOWN[@]}" -gt 0 ] || {
        echo "shell-common.sh: shell registry has no records: $SHELL_REGISTRY" >&2
        return 1
    }
}

# Absolute path of a shell's Hyprland Lua config. "~/" in the registry means
# $HOME; anything else is relative to ~/.config/hypr (hyprland.lua resolves
# the same record the same way).
shell_config_path() {
    local record config
    for record in "${SHELL_RECORDS[@]}"; do
        [ "${record%%|*}" = "$1" ] || continue
        config=${record#*|}
        config=${config%%|*}
        case "$config" in
        \~/*) echo "$HOME/${config#\~/}" ;;
        *) echo "$HYPR_DIR/$config" ;;
        esac
        return 0
    done
    return 1
}

load_registry || return 1

# ── Process teardown ─────────────────────────────────────────────────────────
# TERM→KILL escalation limit (10 × 0.1s ≈ 1s).
TERM_POLL_ITERS=10
TERM_POLL_INTERVAL=0.1

# TERM first, escalate to KILL only for survivors. Patterns must be
# anchored (-x exact name, or -f with a distinctive phrase) so unrelated
# processes (e.g. an editor with an ambxst file open) are never matched.
#
# -A (--ignore-ancestors) is not optional: with -f, pgrep/pkill match the whole
# command line, so ANY ancestor of this script whose command line merely contains
# the pattern is a hit — including the shell that invoked us. That is not
# theoretical: a `bash -c` whose text mentioned "quickshell -n -p .../omarchy/shell"
# was TERMed by this function mid-switch, killing the script that was running it.
# -A excludes our own ancestors and costs nothing.
kill_matching() {
    local flag="$1" pattern="$2"
    pkill -A "$flag" "$pattern" 2>/dev/null || return 0
    # Poll up to 1s, bail immediately when process exits
    local i=0
    while [ "$i" -lt "$TERM_POLL_ITERS" ]; do
        pgrep -A "$flag" "$pattern" >/dev/null 2>&1 || return 0
        sleep "$TERM_POLL_INTERVAL"
        i=$((i + 1))
    done
    # Still alive after 1s — escalate to KILL
    pkill -9 -A "$flag" "$pattern" 2>/dev/null
}

# ── Active shell ─────────────────────────────────────────────────────────────
# active.conf holds a bare shell name; older versions wrote a
# "source = ~/.config/hypr/shells/<name>.conf" line, still accepted here.
# (hyprland.lua:read_active_shell is the Lua parser of the same contract —
# different runtime, kept separate, but the accepted forms must stay in sync.)
current_shell() {
    [ -f "$ACTIVE" ] || {
        echo none
        return
    }
    local src
    src=$(grep -m1 -v '^[[:space:]]*\(#.*\)\?$' "$ACTIVE" |
        sed 's/^source[[:space:]]*=[[:space:]]*//; s/.*shells\///; s/\.conf.*//; s/\.lua.*//; s/[[:space:]]*$//')
    echo "${src:-none}"
}

# ── caelestia / novae: one identity, two installs ───────────────────────────
# novae is a sibling fork of caelestia-dots/shell: same Quickshell
# config name ("caelestia"), same Caelestia QML module, same ~/.config/caelestia
# and ~/.local/state/caelestia. Only one can be installed at a time, so the
# identity is SWAPPED, not duplicated — two links retargeted by switch-shell.sh.
# Every other shell leaves the pair exactly where it is.
CAELESTIA_QS_LINK="$HOME/.config/quickshell/caelestia"
CAELESTIA_CONF_LINK="$HOME/.config/caelestia"
CAELESTIA_FORK_QML="$HOME/.local/share/caelestia-fork/quickshell/caelestia"
# setup-caelestia.sh and update-shells.sh honour CAELESTIA_DEV for the checkout,
# so the config dir follows the same override.
CAELESTIA_FORK_CONF="${CAELESTIA_DEV:-$HOME/Projects/shell/real}/caelestia-configs"
NOVAE_PREFIX="$HOME/.local/share/novae/prefix"
NOVAE_QML="$NOVAE_PREFIX/etc/xdg/quickshell/caelestia"
NOVAE_CONF="$HOME/.local/share/novae/config"

# path_without_prefix <colon-list> <prefix> — drop entries equal to <prefix>
# or below it. Used by switch-shell.sh so a terminal/session started under one
# caelestia variant cannot leak its QML/CLI paths into the other.
path_without_prefix() {
    local rest="$1" prefix="$2" item out=""
    while [ -n "$rest" ]; do
        case "$rest" in
        *:*) item=${rest%%:*}; rest=${rest#*:} ;;
        *) item=$rest; rest="" ;;
        esac
        case "$item" in
        "$prefix" | "$prefix"/*) continue ;;
        esac
        out="${out:+$out:}$item"
    done
    printf '%s\n' "$out"
}

# variant_targets <name> — "<qml dir>|<config dir>" for a shell that shares the
# caelestia identity; returns 1 for every other shell.
variant_targets() {
    case "$1" in
    caelestia) echo "$CAELESTIA_FORK_QML|$CAELESTIA_FORK_CONF" ;;
    novae) echo "$NOVAE_QML|$NOVAE_CONF" ;;
    *) return 1 ;;
    esac
}

# variant_env <name> — "<QML2_IMPORT_PATH> <CAELESTIA_LIB_DIR>" for the plugin
# that belongs to that variant. The fork's plugin lives in ~/.local/lib and its
# M3Shapes shadows the packaged one, so novae must see only its own prefix.
variant_env() {
    case "$1" in
    caelestia) echo "$HOME/.local/lib/qt6/qml $HOME/.local/lib/caelestia" ;;
    novae) echo "$NOVAE_PREFIX/lib/qt6/qml $NOVAE_PREFIX/lib/caelestia" ;;
    *) return 1 ;;
    esac
}

# variant_installed <name> — whether the variant can actually be started. True
# for every shell that does not share the identity.
variant_installed() {
    local targets qml conf
    targets=$(variant_targets "$1") || return 0
    qml=${targets%%|*}
    conf=${targets#*|}
    [ -d "$conf" ] || return 1
    if [ "$1" = novae ]; then
        # A QML tree without its plugin starts and dies with "not a type"; the
        # v1 shell also needs its C++ CLI and libcaelestia, both built by the
        # same setup hook. By then the switch has already killed the running
        # shell.
        [ -d "$qml" ] && [ -d "$NOVAE_PREFIX/lib/qt6/qml/Caelestia" ] &&
            [ -x "$NOVAE_PREFIX/bin/caelestia" ] &&
            compgen -G "$NOVAE_PREFIX/lib/libcaelestia.so.*" >/dev/null
        return
    fi
    [ -d "$qml" ] && return 0
    # Pre-migration, or straight after the fork's own installer: its QML is a
    # real directory at the link, not parked yet. That is an installed fork.
    [ -d "$CAELESTIA_QS_LINK" ] && [ ! -L "$CAELESTIA_QS_LINK" ]
}

# unique_backup <path> — "<path>.bak-<timestamp>", suffixed until unused. Two
# backups inside one second would otherwise make `mv` move the second directory
# INTO the first one, silently changing what the first backup holds.
unique_backup() {
    local base dest n=1
    base="$1.bak-$(date +%Y%m%d-%H%M%S)"
    dest="$base"
    while [ -e "$dest" ]; do
        dest="$base-$n"
        n=$((n + 1))
    done
    echo "$dest"
}

# activate_shell_variant <name> — retarget the caelestia identity at <name>.
# No-op for every other shell. Called by switch-shell.sh (after the teardown,
# before the reload) and by setup-caelestia.sh / setup-novae.sh.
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
            aside=$(unique_backup "$CAELESTIA_FORK_QML")
            echo "!! $CAELESTIA_QS_LINK is a real directory — previous copy parked at $aside" >&2
            mv "$CAELESTIA_FORK_QML" "$aside" || return 1
        else
            echo "!! $CAELESTIA_QS_LINK is a real directory — parking it at $CAELESTIA_FORK_QML" >&2
        fi
        mkdir -p "$(dirname "$CAELESTIA_FORK_QML")" || return 1
        mv "$CAELESTIA_QS_LINK" "$CAELESTIA_FORK_QML" || return 1
    fi

    # Same for the settings dir: `ln -sfn` into a real directory would create the
    # link INSIDE it and leave the other variant's shell.json in force, while
    # reporting success.
    if [ -d "$CAELESTIA_CONF_LINK" ] && [ ! -L "$CAELESTIA_CONF_LINK" ]; then
        aside=$(unique_backup "$CAELESTIA_CONF_LINK")
        echo "!! $CAELESTIA_CONF_LINK is a real directory — backing it up to $aside" >&2
        mv "$CAELESTIA_CONF_LINK" "$aside" || return 1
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
