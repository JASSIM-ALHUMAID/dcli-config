#!/bin/bash
# Bootstrap my custom Caelestia shell (fork of caelestia-dots/shell).
# origin = JASSIM-ALHUMAID/my-caelestia, upstream = caelestia-dots/shell
#
# Layout this script produces:
#   ~/Projects/shell/real              — the fork checkout (source of truth)
#   ~/.config/quickshell/caelestia     — built QML config (overrides /etc/xdg)
#   ~/.config/caelestia                — symlink -> fork/caelestia-configs
#
# After setup, use the repo's own scripts:
#   ./scripts/sync-live.sh             — sync QML + restart shell
#   scripts/install.sh --skip-sddm    — rebuild C++ plugin
#
# Safe to re-run: it never clones over or rebuilds an existing setup.
set -euo pipefail

# shellcheck source=lib/hook-common.sh disable=SC1091
. "$(dirname "$(readlink -f "$0")")/lib/hook-common.sh" || exit 1

REPO_URL="https://github.com/JASSIM-ALHUMAID/my-caelestia.git"
UPSTREAM_URL="https://github.com/caelestia-dots/shell.git"
# The fork's default branch is `main` (a mirror of upstream), so a bare clone
# lands on the WRONG branch — the customizations live on my-caelestia.
# Pin it explicitly, like setup-ambxst.sh and setup-end4.sh already do.
REPO_BRANCH="my-caelestia"
REPO_DIR="${CAELESTIA_DEV:-$REAL_HOME/Projects/shell/real}"
QS_CONF="$REAL_HOME/.config/quickshell/caelestia"
CAEL_CONF="$REAL_HOME/.config/caelestia"

# ── caelestia / cykler variant swap ─────────────────────────────────────────
# cykler shares this shell's Quickshell config name, so the two links are
# swapped (lib/shell-common.sh:activate_shell_variant). Hooks may run as root and
# the links belong to the user, so the swap runs under as_user with the real
# user's HOME.
SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shell-common owns the variant paths compared below, and derives them from HOME.
HOME="$REAL_HOME"
export HOME
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1
activate_variant() {
    as_user env HOME="$REAL_HOME" bash -c \
        '. "$1/lib/shell-common.sh" && activate_shell_variant "$2"' _ "$SCRIPT_DIR" "$1"
}

# Starship: the live config is ~/starship.toml (regenerated from the fork's
# starship.toml.template by starship-theme.py on every wallpaper/theme change);
# ~/.config/starship.toml must be a symlink to it. Seed the file from the
# fork's snapshot so the prompt works before the first theme change.
ensure_starship() {
    if [ ! -f "$REAL_HOME/starship.toml" ] && [ -f "$CAEL_CONF/starship.toml" ]; then
        as_user cp "$CAEL_CONF/starship.toml" "$REAL_HOME/starship.toml"
        echo ":: Seeded ~/starship.toml from the fork (regenerates on first theme change)"
    fi
    if [ ! -e "$REAL_HOME/.config/starship.toml" ] && [ -f "$REAL_HOME/starship.toml" ]; then
        as_user ln -s "$REAL_HOME/starship.toml" "$REAL_HOME/.config/starship.toml"
        echo ":: Symlinked ~/.config/starship.toml -> ~/starship.toml"
    fi
}

# If the QML link points at the other caelestia variant (cykler), swap back
# BEFORE the checks below read $QS_CONF and before the installer writes through
# it — otherwise the fork's QML lands in cykler's prefix. A real directory needs
# nothing here: the installer writes into it and the post-install call parks it.
if [ -L "$QS_CONF" ] && [ "$(readlink -f "$QS_CONF")" != "$(readlink -f "$CAELESTIA_FORK_QML")" ]; then
    echo ":: Detaching $QS_CONF from the other caelestia variant"
    activate_variant caelestia || exit 1
fi

# Already fully set up?
if [ -d "$REPO_DIR/.git" ] && [ -e "$QS_CONF/shell.qml" ] && [ -L "$CAEL_CONF" ]; then
    ensure_starship
    echo ":: Caelestia fork already set up ($REPO_DIR) — nothing to do."
    exit 0
fi

# 1) Clone
if [ ! -d "$REPO_DIR/.git" ]; then
    require_clonable "$REPO_DIR" || exit 1
    confirm_clone "Caelestia fork" "$REPO_DIR" caelestia
    as_user mkdir -p "$(dirname "$REPO_DIR")"
    if as_user gh auth status >/dev/null 2>&1; then
        as_user gh repo clone "$REPO_URL" "$REPO_DIR" -- --branch "$REPO_BRANCH"
    else
        as_user git clone --branch "$REPO_BRANCH" "$REPO_URL" "$REPO_DIR"
    fi
    as_user git -C "$REPO_DIR" remote add upstream "$UPSTREAM_URL"
fi

# 2) Build + install the shell (only if not already installed)
if [ ! -e "$QS_CONF/shell.qml" ]; then
    cd "$REPO_DIR"
    if as_user git -C "$REPO_DIR" describe --tags --abbrev=0 >/dev/null 2>&1; then
        as_user fish devfiles/install-user.fish
    else
        echo ":: No git tag reachable — using untagged installer"
        as_user fish devfiles/install-user-untagged.fish
    fi
else
    echo ":: Shell already installed at $QS_CONF — skipping build."
fi

# 3) Symlink ~/.config/caelestia -> fork/caelestia-configs
ensure_symlink "$REPO_DIR/caelestia-configs" "$CAEL_CONF" backup || exit 1

# Park the freshly installed QML directory and re-link the identity; a no-op
# when the installer wrote into the parked fork dir it was already pointed at.
activate_variant caelestia || exit 1

ensure_starship

echo ":: Caelestia fork setup complete."
echo ":: Day-to-day workflow: edit files in $REPO_DIR, then run:"
echo "     ./scripts/sync-live.sh"
echo ""
echo ":: Optional (not automated): the SDDM and GRUB themes live in the fork too."
echo "   Install them interactively with:"
echo "     cd $REPO_DIR && ./install.fish   (options 3 = SDDM, 4 = GRUB)"
