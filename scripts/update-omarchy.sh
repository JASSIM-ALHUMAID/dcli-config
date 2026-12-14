#!/bin/bash
# Update the omarchy shell: pulls latest from basecamp/omarchy (branch quattro)
# and rebuilds owe, the video wallpaper engine it drives.
#
# There is no personal fork and the checkout carries no local patches — the
# customisations live in this repo (dotfiles/hypr/shells/omarchy/hyprland.lua)
# and in ~/.config/omarchy — so this is a plain fast-forward. If it refuses,
# something wrote into the checkout and that is worth looking at before forcing.
#
# v4.0 "Quattro" is at release-candidate stage (final ships imminently); it
# still moves daily, so expect to run this often.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1
# shell-common derives every path from HOME, and dcli hooks may run as root.
HOME="$REAL_HOME"
export HOME
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

REPO_DIR="$REAL_HOME/.local/share/omarchy"
OWE_DIR="$REAL_HOME/.local/src/owe"

require_checkout "$REPO_DIR" omarchy setup-omarchy.sh || exit 1

# The wallpaper engine is a source checkout under ~/.local, installed by the
# setup hook. Its installer is idempotent and runs the upstream test suite, so
# re-running it here is the single build definition for both setup and update.
update_owe() {
    [ -d "$OWE_DIR/.git" ] || return 0
    echo ":: Updating owe (video wallpaper engine)"
    fast_forward_pull "$OWE_DIR"
    as_user_session bash "$OWE_DIR/packaging/install.sh"
    # Undo the installer's session-wide enable: the shell owns this service.
    # disable only drops the autostart link; the installer also (re)starts the
    # daemon, and left running it paints over whichever shell is live. Stop it
    # too, unless omarchy is the live shell (then the renderer IS the wallpaper).
    as_user_session systemctl --user disable owed.service || return 1
    if [ "$(current_shell)" != omarchy ]; then
        as_user_session systemctl --user stop owed.service || return 1
    fi
}

if [ -n "$(as_user git -C "$REPO_DIR" status --porcelain)" ]; then
    echo "!! $REPO_DIR has local changes — refusing to pull:" >&2
    as_user git -C "$REPO_DIR" status --short >&2
    exit 1
fi

before=$(as_user git -C "$REPO_DIR" rev-parse HEAD)

echo ":: Updating omarchy (quattro branch)"
fast_forward_pull "$REPO_DIR"

after=$(as_user git -C "$REPO_DIR" rev-parse HEAD)

if [ "$before" = "$after" ]; then
    echo ":: Already up to date ($(as_user cat "$REPO_DIR/version"))"
else
    echo ":: Updated to $(as_user cat "$REPO_DIR/version"):"
    as_user git -C "$REPO_DIR" log --oneline "$before..$after"

    # Upstream ships migrations for things installed by install.sh (system units,
    # /etc files). We do not run them — see setup-omarchy.sh — but a migration that
    # touches the shell or its Hyprland defaults is worth reading.
    if as_user git -C "$REPO_DIR" diff --name-only "$before..$after" | grep -qE '^(migrations|install)/'; then
        echo "!! This update touched migrations/ or install/ — check whether any of it"
        echo "   applies to a checkout-only setup before assuming the shell is fine."
    fi
fi

# Runs after the omarchy report, and even when the shell did not move: owe has
# its own release cadence.
update_owe

# Stills, intros and loops ship from three separate repos, never this checkout.
bash "$SCRIPT_DIR/update-omarchy-assets.sh" || exit 1

echo ":: omarchy updated — restart the shell with switch-shell.sh omarchy"
