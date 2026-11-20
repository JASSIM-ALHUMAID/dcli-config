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
        echo "!! cykler did not stop — refusing to install over a running shell" >&2
        echo "!! switch away (scripts/switch-shell.sh caelestia) and re-run this script" >&2
        exit 1
    fi
fi

bash "$SCRIPT_DIR/setup-cykler.sh" || exit 1

if [ "$was_active" = 1 ]; then
    bash "$SCRIPT_DIR/switch-shell.sh" cykler
else
    echo ":: cykler-caelestia updated — switch with: scripts/switch-shell.sh cykler"
fi
