#!/bin/bash
# Update novae: fast-forward the shell, lib and CLI checkouts, then rebuild and
# reinstall into the user-level prefix by re-running setup-novae.sh (the one
# build definition). Never runs novae's own update.sh / rebuild.sh /
# shell-update.sh: they configure prefix=/ and install through pkexec.
#
# While novae is the active shell it is stopped first — cmake --install rewrites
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

BASE_DIR="$HOME/.local/share/novae"
REPO_DIR="$BASE_DIR/repo"
LIB_DIR="$BASE_DIR/lib"
CLI_DIR="$BASE_DIR/cli"
# quickshell exits well inside this; the build must not start on a live tree.
QUIT_POLL_ITERS=50
QUIT_POLL_INTERVAL=0.1

require_checkout "$REPO_DIR" novae setup-novae.sh || exit 1

update_checkout() {
    local dir="$1" label="$2" changes
    if [ ! -d "$dir/.git" ]; then
        echo ":: $label not cloned — setup-novae.sh will clone it"
        return 0
    fi
    changes=$(local_changes "$dir") || {
        echo "!! $label: cannot read git status — refusing to update" >&2
        return 1
    }
    if [ -n "$changes" ]; then
        echo "!! $label has tracked local changes — refusing to update it" >&2
        printf '%s\n' "$changes" | sed 's/^/     /' >&2
        return 1
    fi
    echo ":: Updating $label (main branch)"
    fast_forward_pull "$dir"
}

# lib and the CLI are released with the shell since v1.0.0; fast-forward all
# three so the rebuild uses the matching versions. A missing checkout is cloned
# by setup-novae.sh below.
update_checkout "$REPO_DIR" "novae" || exit 1
update_checkout "$LIB_DIR" "novae lib (caelestia-lib)" || exit 1
update_checkout "$CLI_DIR" "novae CLI" || exit 1

was_active=0
if [ "$(current_shell)" = novae ]; then
    was_active=1
    echo ":: novae is active — stopping it for the install"
    # The same verb as switch-shell.sh:quit_caelestia; the CLI owns teardown.
    command -v qs >/dev/null 2>&1 && qs -c caelestia kill 2>/dev/null
    i=0
    while [ "$i" -lt "$QUIT_POLL_ITERS" ] && pgrep -A -f "qs -c caelestia" >/dev/null 2>&1; do
        sleep "$QUIT_POLL_INTERVAL"
        i=$((i + 1))
    done
    # The install rewrites the live QML tree and the plugin .so. If the shell is
    # still up, nothing good comes of installing underneath it: fail loudly, the
    # running session is untouched, and the next attempt starts from there.
    if pgrep -A -f "qs -c caelestia" >/dev/null 2>&1; then
        echo "!! novae did not stop — refusing to install over a running shell" >&2
        echo "!! switch away (scripts/switch-shell.sh caelestia) and re-run this script" >&2
        exit 1
    fi
fi

bash "$SCRIPT_DIR/setup-novae.sh" || exit 1

if [ "$was_active" = 1 ]; then
    bash "$SCRIPT_DIR/switch-shell.sh" novae
else
    echo ":: novae updated — switch with: scripts/switch-shell.sh novae"
fi
