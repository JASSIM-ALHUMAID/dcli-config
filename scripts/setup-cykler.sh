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
# and the settings seed only fills files that are absent. Re-running while cykler
# is the LIVE shell installs over a running tree — use scripts/update-cykler.sh,
# which stops the shell first and relaunches it afterwards.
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
# cli.json is not seeded either: the fork's holds only postHook chains that call
# `sudo` and scripts that do not exist here, so absent means nothing to run.

# Convert the fork's `hl.config({ env = { ... } })` block into the
# `hl.env(KEY, VALUE)` calls Hyprland actually applies. Hyprland accepts a table
# inside hl.config and silently drops it, so a seeded file left every
# Hyprland-spawned `caelestia shell -d` on the session-wide fork plugin path
# (environment.d + uwsm/env) and cykler died on `ScrollGain is not a type`.
# A block holding anything besides env entries is printed back unchanged; the
# check in seed_settings then fails the install instead of this pass dropping a
# setting.
rewrite_env_block() {
    local file="$1" tmp
    tmp=$(as_user mktemp "$file.XXXXXX") || return 1
    if ! as_user awk '
        {
            if (!in_block) {
                if ($0 ~ /^hl\.config\(\{[[:space:]]*$/) { in_block = 1; buf = $0; next }
                print; next
            }
            buf = buf "\n" $0
            if ($0 !~ /^[[:space:]]*\}\)[[:space:]]*$/) next
            in_block = 0

            n = split(buf, line, "\n")
            if (line[2] !~ /^[[:space:]]*env[[:space:]]*=[[:space:]]*\{[[:space:]]*$/ ||
                line[n - 1] !~ /^[[:space:]]*\},[[:space:]]*$/) { print buf; next }

            ok = 1
            out = ""
            for (i = 3; i <= n - 2; i++) {
                l = line[i]
                if (l ~ /^[[:space:]]*$/) { out = out "\n"; continue }
                if (l ~ /^[[:space:]]*--/) {
                    sub(/^[[:space:]]+/, "", l)
                    out = out l "\n"
                    continue
                }
                if (l !~ /^[[:space:]]*\{[[:space:]]*"[^"]+"/) { ok = 0; break }
                sub(/^[[:space:]]*\{[[:space:]]*"/, "", l)
                key = l
                sub(/".*$/, "", key)
                val = l
                sub(/^[^"]*"[[:space:]]*,[[:space:]]*/, "", val)
                sub(/[[:space:]]*\},?[[:space:]]*$/, "", val)
                out = out "hl.env(\"" key "\", " val ")\n"
            }
            if (ok) printf "%s", out
            else print buf
        }
    ' "$file" | as_user tee "$tmp" >/dev/null; then
        as_user rm -f "$tmp"
        return 1
    fi
    if cmp -s "$file" "$tmp"; then
        as_user rm -f "$tmp"
        return 0
    fi
    as_user mv "$tmp" "$file"
}

seed_settings() {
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
-- Env. Hyprland applies env through hl.env(KEY, VALUE); a table inside
-- hl.config is accepted and silently dropped, which leaves the shell on the
-- session-wide fork plugin path and it dies on "ScrollGain is not a type".
hl.env("QML2_IMPORT_PATH", "$PREFIX/lib/qt6/qml")
hl.env("CAELESTIA_LIB_DIR", "$PREFIX/lib/caelestia")
hl.env("QT_FFMPEG_DECODING_HW_DEVICE_TYPES", "none")
EOF
        echo ":: Wrote a minimal hypr-user.lua for cykler"
    fi
    rewrite_env_block "$CONF_DIR/hypr-user.lua" || return 1
    # At login nothing runs switch-shell.sh: execs.lua starts the shell through
    # PATH with the compositor's env, which hypr-user.lua's hl.env calls set.
    # Point it at cykler's prefix — the fork's ~/.local/lib would load the
    # fork's plugin.
    if grep -q 'os\.getenv("HOME") \.\. "/\.local/lib/qt6/qml"' "$CONF_DIR/hypr-user.lua"; then
        as_user sed -i -E \
            -e "s|os\.getenv\(\"HOME\"\) \.\. \"[^\"]*/qt6/qml\"|\"$PREFIX/lib/qt6/qml\"|" \
            -e "s|os\.getenv\(\"HOME\"\) \.\. \"[^\"]*/caelestia\"|\"$PREFIX/lib/caelestia\"|" \
            "$CONF_DIR/hypr-user.lua"
    fi
    # A bare path grep would also pass on the ignored table form, which is the
    # exact bug this rewrite exists to prevent.
    if ! grep -qF 'hl.env("QML2_IMPORT_PATH"' "$CONF_DIR/hypr-user.lua" ||
        ! grep -qF "$PREFIX/lib/qt6/qml" "$CONF_DIR/hypr-user.lua"; then
        echo "!! $CONF_DIR/hypr-user.lua does not set QML2_IMPORT_PATH through hl.env()" >&2
        echo "!! fix it by hand; cykler will otherwise load the fork's plugin" >&2
        return 1
    fi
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
