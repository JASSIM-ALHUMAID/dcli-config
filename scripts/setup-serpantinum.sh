#!/bin/bash
# Bootstrap the serpantinum shell - ilyamiro/serpantinum, a Quickshell desktop
# launched by its own daemon, serpantinumd.
#
# Upstream's installer is never run: it rewrites ~/.config/hypr (dcli owns the
# compositor config), copies kitty/cava/fastfetch configs and sets up SDDM and
# system services (dcli owns those layers too, and the repo rules forbid it).
#
# Layout this script produces:
#   ~/.local/share/serpantinum        - upstream checkout on master (source of
#                                       truth; bin/serpantinumd runs from it)
#   ~/.config/serpantinum/settings.json - seeded from the checkout's defaults
#                                       only when absent (upstream's manual
#                                       package step merges defaults; a hook
#                                       that re-runs must not stomp live values)
#
# Launched per-session by ~/.config/hypr/shells/serpantinum/hyprland.lua
# (`serpantinumd start`); switch with scripts/switch-shell.sh serpantinum.
#
# Safe to re-run: it never clones over an existing checkout and never
# overwrites an existing settings file.
set -euo pipefail

# shellcheck source=lib/hook-common.sh disable=SC1091
. "$(dirname "$(readlink -f "$0")")/lib/hook-common.sh" || exit 1

REPO_URL="https://github.com/ilyamiro/serpantinum.git"
REPO_BRANCH="master"
REPO_DIR="$REAL_HOME/.local/share/serpantinum"
SETTINGS="$REAL_HOME/.config/serpantinum/settings.json"

# 1) Clone upstream on master. No submodules.
clone_checkout "$REPO_DIR" "$REPO_URL" "$REPO_BRANCH" serpantinum || exit 1

# 2) Seed the shell's settings once. Runtime dependencies are module packages
#    (modules/shell-serpantinum.yaml), so every sync re-checks them.
if [ ! -f "$SETTINGS" ]; then
    as_user mkdir -p "$(dirname "$SETTINGS")"
    as_user install -m644 "$REPO_DIR/config/serpantinum/settings.json" "$SETTINGS"
    echo ":: seeded $SETTINGS from the checkout's defaults"
fi

echo ":: serpantinum shell ready - launch with serpantinumd start, switch with switch-shell.sh serpantinum"
