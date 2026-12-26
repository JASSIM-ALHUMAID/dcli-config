#!/bin/bash
# Bootstrap novae — novae-dots/shell, a sibling fork of caelestia-dots/shell
# that runs as the SAME Quickshell config name as the caelestia fork
# ("caelestia"). Only one of the two is installed at a time;
# scripts/lib/shell-common.sh:activate_shell_variant swaps the identity.
#
# Since v1.0.0 the shell builds against caelestia-lib (novae-dots/lib) and
# ships its own C++ caelestia CLI (novae-dots/cli); both are built here into
# the same user prefix, next to the shell.
#
# Layout this script produces (all user-level — no sudo, nothing in /usr or /etc):
#   ~/.local/share/novae/repo    — shell checkout (branch main)
#   ~/.local/share/novae/lib     — caelestia-lib checkout (branch main)
#   ~/.local/share/novae/cli     — caelestia CLI checkout (branch main)
#   ~/.local/share/novae/prefix  — cmake install prefix (lib, CLI, QML, plugin)
#     bin/caelestia                        — the v1 C++ CLI (variant PATH override)
#     etc/xdg/quickshell/caelestia         — the QML config
#     lib/qt6/qml/Caelestia                — the built plugin + caelestia-lib QML
#     lib/caelestia                        — the helper bin dir
#   ~/.local/share/novae/config  — novae's own settings dir
#
# Never run novae's own install.sh / update.sh / rebuild.sh / shell-update.sh:
# they configure prefix=/ and install through pkexec (and its installer installs
# the CLI stack with sudo). Updates go through scripts/update-novae.sh, which
# re-runs this script.
#
# Safe to re-run: the clones are skipped when present, the builds are
# incremental, and the settings seed only fills files that are absent. Re-running
# while novae is the LIVE shell installs over a running tree — use
# scripts/update-novae.sh, which stops the shell first and relaunches it.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1
# shell-common derives every path from HOME, and dcli hooks may run as root.
HOME="$REAL_HOME"
export HOME
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

REPO_URL="https://github.com/novae-dots/shell.git"
LIB_URL="https://github.com/novae-dots/lib.git"
CLI_URL="https://github.com/novae-dots/cli.git"
FTXUI_URL="https://github.com/ArthurSonzogni/FTXUI.git"
FTXUI_TAG="v7.0.3"
REPO_BRANCH="main"
BASE_DIR="$HOME/.local/share/novae"
OLD_BASE_DIR="$HOME/.local/share/cykler-caelestia"
REPO_DIR="$BASE_DIR/repo"
LIB_DIR="$BASE_DIR/lib"
CLI_DIR="$BASE_DIR/cli"
PREFIX="$BASE_DIR/prefix"
CONF_DIR="$BASE_DIR/config"
FORK_CONF="$HOME/Projects/shell/real/caelestia-configs"
# Shell, lib and CLI checkouts may lack tags (a shallow clone); CMake aborts
# without -DVERSION when `git describe` finds none.
UNTAGGED_VERSION="0.0.0-novae"

# ── Migration + layout ──────────────────────────────────────────────────────
# The shell was called cykler-caelestia before upstream renamed it to novae.
# Move the old tree once so the existing checkout, settings and build stay.
migrate_legacy_layout() {
    [ -e "$OLD_BASE_DIR" ] || return 0
    if [ -e "$BASE_DIR" ]; then
        echo "!! both $OLD_BASE_DIR and $BASE_DIR exist — move/remove the old tree by hand" >&2
        return 1
    fi
    echo ":: Migrating $OLD_BASE_DIR -> $BASE_DIR"
    as_user mv "$OLD_BASE_DIR" "$BASE_DIR"
}

ensure_origin() {
    local dir="$1" url="$2" current
    [ -d "$dir/.git" ] || return 0
    current=$(as_user git -C "$dir" remote get-url origin 2>/dev/null) || return 0
    [ "$current" = "$url" ] && return 0
    echo ":: Pointing $(basename "$dir") origin at $url"
    as_user git -C "$dir" remote set-url origin "$url"
}

# ── Build helpers ───────────────────────────────────────────────────────────
# A build directory configured for another source path (after the directory
# move above) cannot be reused; CMake refuses to configure and keeps the stale
# cache. Remove just the build dir, never the checkout.
prepare_build_dir() {
    local dir="$1" build="$1/build" cached=""
    if [ -f "$build/CMakeCache.txt" ]; then
        cached=$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$build/CMakeCache.txt" | head -n1)
        if [ -n "$cached" ] && [ "$cached" != "$dir" ]; then
            echo ":: $build was configured for $cached — clearing it"
            as_user rm -rf "$build" || return 1
        fi
    fi
}

checkout_version() {
    local dir="$1" version
    if version=$(as_user git -C "$dir" describe --tags --abbrev=0 2>/dev/null); then
        printf '%s\n' "${version#v}"
    else
        printf '%s\n' "$UNTAGGED_VERSION"
    fi
}

ftxui_installed() {
    local file="$PREFIX/lib/cmake/ftxui/ftxui-config-version.cmake" version
    [ -f "$file" ] || return 1
    version=$(sed -n 's/^set(PACKAGE_VERSION "\([0-9.]*\)").*/\1/p' "$file" | head -n1)
    [ -n "$version" ] &&
        [ "$(printf '%s\n' 7 "$version" | sort -V | head -n1)" = 7 ]
}

# The C++ CLI requires ftxui >= 7, which Arch does not package; upstream builds
# it from source into /usr/local. Build it into the user prefix instead so no
# step of this hook needs root.
build_ftxui() {
    ftxui_installed && return 0
    local tmp rc=0
    tmp=$(as_user mktemp -d "${TMPDIR:-/tmp}/novae-ftxui.XXXXXX") || return 1
    echo ":: Building ftxui $FTXUI_TAG into the user prefix"
    if as_user git clone --depth 1 --branch "$FTXUI_TAG" "$FTXUI_URL" "$tmp/ftxui" &&
        as_user cmake -S "$tmp/ftxui" -B "$tmp/build" -G Ninja \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_INSTALL_PREFIX="$PREFIX" \
            -DFTXUI_BUILD_EXAMPLES=OFF \
            -DFTXUI_BUILD_DOCS=OFF \
            -DFTXUI_BUILD_TESTS=OFF \
            -DFTXUI_ENABLE_INSTALL=ON &&
        as_user cmake --build "$tmp/build" &&
        as_user cmake --install "$tmp/build"; then
        rc=0
    else
        rc=1
    fi
    as_user rm -rf "$tmp"
    return "$rc"
}

build_lib() {
    local version
    version=$(checkout_version "$LIB_DIR")
    prepare_build_dir "$LIB_DIR" || return 1
    # INSTALL_SUDOERS=OFF keeps the theme helper rules out of /etc/sudoers.d;
    # the helper binary itself still installs under the user prefix.
    as_user env CMAKE_PREFIX_PATH="$PREFIX" cmake -S "$LIB_DIR" -B "$LIB_DIR/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_INSTALL_RPATH="$PREFIX/lib" \
        -DDISTRIBUTOR=novae \
        -DVERSION="$version" \
        -DINSTALL_SUDOERS=OFF || return 1
    as_user cmake --build "$LIB_DIR/build" || return 1
    as_user cmake --install "$LIB_DIR/build" || return 1
}

build_cli() {
    local version
    version=$(checkout_version "$CLI_DIR")
    prepare_build_dir "$CLI_DIR" || return 1
    as_user env CMAKE_PREFIX_PATH="$PREFIX" cmake -S "$CLI_DIR" -B "$CLI_DIR/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_INSTALL_RPATH="$PREFIX/lib" \
        -DDISTRIBUTOR=novae \
        -DVERSION="$version" || return 1
    as_user cmake --build "$CLI_DIR/build" || return 1
    as_user cmake --install "$CLI_DIR/build" || return 1
}

build_and_install() {
    local version
    version=$(checkout_version "$REPO_DIR")
    prepare_build_dir "$REPO_DIR" || return 1
    # The plugin's include dirs are PRIVATE to its QML modules, so the shell
    # only finds <caelestia/...> headers when the prefix is an explicit include
    # path (on a system install /usr/include is implicit; a user prefix is not).
    # CMAKE_INSTALL_RPATH makes the plugin find libcaelestia.so.1 in the prefix.
    as_user env CMAKE_PREFIX_PATH="$PREFIX" cmake -S "$REPO_DIR" -B "$REPO_DIR/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_INSTALL_RPATH="$PREFIX/lib" \
        -DCMAKE_CXX_FLAGS="-I$PREFIX/include" \
        -DDISTRIBUTOR=novae \
        -DVERSION="$version" || return 1
    as_user cmake --build "$REPO_DIR/build" || return 1
    as_user cmake --install "$REPO_DIR/build" || return 1
    # cmake never deletes files dropped between versions; stale QML shadows the
    # new modules (the v1.0.0 release notes call this out for Colours.qml).
    if [ -f "$REPO_DIR/scripts/prune-install.sh" ]; then
        as_user bash "$REPO_DIR/scripts/prune-install.sh" "$REPO_DIR/build/install_manifest.txt" || return 1
    fi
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
# (environment.d + uwsm/env) and novae died on `ScrollGain is not a type`.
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

# The v1 CLI lives in prefix/bin and its component manifests in prefix/share;
# both must be visible to Hyprland-spawned shells for a cold login. hyprland.lua
# re-asserts PATH/XDG_DATA_DIRS for the active variant on every reload; this
# keeps the same values in the per-shell hypr-user.lua for login startup.
ensure_variant_path_env() {
    local file="$1"
    if ! grep -qF 'hl.env("PATH"' "$file"; then
        as_user tee -a "$file" >/dev/null <<EOF

hl.env("PATH", "$PREFIX/bin:" .. (os.getenv("PATH") or "/usr/local/bin:/usr/bin:/bin"))
EOF
    fi
    if ! grep -qF 'hl.env("XDG_DATA_DIRS"' "$file"; then
        as_user tee -a "$file" >/dev/null <<EOF
hl.env("XDG_DATA_DIRS", "$PREFIX/share:" .. (os.getenv("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"))
EOF
    fi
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
        echo ":: Wrote a minimal hypr-user.lua for novae"
    fi
    # A tree migrated from the old cykler-caelestia name still spells the old
    # prefix path in its env lines; the directory moved under it.
    if grep -qF "$OLD_BASE_DIR/prefix" "$CONF_DIR/hypr-user.lua"; then
        as_user sed -i "s|$OLD_BASE_DIR/prefix|$PREFIX|g" "$CONF_DIR/hypr-user.lua"
    fi
    rewrite_env_block "$CONF_DIR/hypr-user.lua" || return 1
    # At login nothing runs switch-shell.sh: execs.lua starts the shell through
    # PATH with the compositor's env, which hypr-user.lua's hl.env calls set.
    # Point it at novae's prefix — the fork's ~/.local/lib would load the
    # fork's plugin.
    if grep -q 'os\.getenv("HOME") \.\. "/\.local/lib/qt6/qml"' "$CONF_DIR/hypr-user.lua"; then
        as_user sed -i -E \
            -e "s|os\.getenv\(\"HOME\"\) \.\. \"[^\"]*/qt6/qml\"|\"$PREFIX/lib/qt6/qml\"|" \
            -e "s|os\.getenv\(\"HOME\"\) \.\. \"[^\"]*/caelestia\"|\"$PREFIX/lib/caelestia\"|" \
            "$CONF_DIR/hypr-user.lua"
    fi
    ensure_variant_path_env "$CONF_DIR/hypr-user.lua"
    # A bare path grep would also pass on the ignored table form, which is the
    # exact bug this rewrite exists to prevent.
    if ! grep -qF 'hl.env("QML2_IMPORT_PATH"' "$CONF_DIR/hypr-user.lua" ||
        ! grep -qF "$PREFIX/lib/qt6/qml" "$CONF_DIR/hypr-user.lua"; then
        echo "!! $CONF_DIR/hypr-user.lua does not set QML2_IMPORT_PATH through hl.env()" >&2
        echo "!! fix it by hand; novae will otherwise load the fork's plugin" >&2
        return 1
    fi
    if ! grep -qF "$PREFIX/bin" "$CONF_DIR/hypr-user.lua"; then
        echo "!! $CONF_DIR/hypr-user.lua does not put $PREFIX/bin on PATH" >&2
        echo "!! fix it by hand; novae will otherwise run the system Python CLI" >&2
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

migrate_legacy_layout || exit 1
clone_checkout "$REPO_DIR" "$REPO_URL" "$REPO_BRANCH" "novae" || exit 1
clone_checkout "$LIB_DIR" "$LIB_URL" "$REPO_BRANCH" "novae lib" || exit 1
clone_checkout "$CLI_DIR" "$CLI_URL" "$REPO_BRANCH" "novae CLI" || exit 1
ensure_origin "$REPO_DIR" "$REPO_URL" || exit 1
ensure_origin "$LIB_DIR" "$LIB_URL" || exit 1
ensure_origin "$CLI_DIR" "$CLI_URL" || exit 1

build_ftxui || exit 1
build_lib || exit 1
build_cli || exit 1
build_and_install || exit 1
seed_settings || exit 1

# Park the fork's real QML directory (first run) and point the identity at the
# shell that is active right now, so the running session keeps what it booted.
# activate_shell_variant also re-parks a real directory left by the fork's own
# installers.
if [ "$(current_shell)" = novae ]; then
    activate_variant novae || exit 1
else
    activate_variant caelestia || exit 1
fi

# novae's Keybinds page reads the defaults from ~/.config/hypr/variables.lua;
# this repo has no such file (the copy lives in the caelestia-dots clone). The
# page degrades to "unavailable" without it, so a missing source is a warning,
# not a failure. ~/.config/hypr is a symlink into dotfiles/hypr — the link is
# gitignored, like ryoku's user.lua/gpu.lua.
VARIABLES_SRC="$HOME/.local/share/caelestia/hypr/variables.lua"
if [ -f "$VARIABLES_SRC" ]; then
    ensure_symlink "$VARIABLES_SRC" "$HOME/.config/hypr/variables.lua" refuse || exit 1
else
    echo "!! $VARIABLES_SRC missing — novae's Keybinds page will show no defaults" >&2
fi

echo ":: novae ready — switch with: scripts/switch-shell.sh novae"
