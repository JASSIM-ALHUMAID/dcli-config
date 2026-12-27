#!/bin/bash
# Launch one of novae's Nexus → Apps default applications.
#
# Nexus writes its picks to ~/.config/caelestia/shell.json (general.apps.*),
# which the shell's own QML reads live. Hyprland's upstream keybinds instead
# run the separate vars.terminal/browser/fileExplorer/audioSettings strings
# from hypr-vars.lua, so a Nexus pick never reached Super+T/W/E or Ctrl+Alt+V.
# novae's overrides.lua routes those keybinds here; reading shell.json at press
# time makes a Nexus change take effect without reloading Hyprland.
#
# usage: launch-novae-app.sh <terminal|browser|explorer|audio|playback>
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

SHELL_JSON="$NOVAE_CONF/shell.json"
EXIT_USAGE=2

usage() {
    echo "usage: launch-novae-app.sh <terminal|browser|explorer|audio|playback>" >&2
    exit "$EXIT_USAGE"
}

[ $# -eq 1 ] || usage
app=$1
case "$app" in
terminal | browser | explorer | audio | playback) ;;
*) usage ;;
esac

command -v jq >/dev/null 2>&1 || {
    echo "!! launch-novae-app: jq is required to read $SHELL_JSON" >&2
    exit 1
}

# Print one argv list of shell.json as NUL-separated strings (empty when the
# key is absent/empty, or when the file is missing/unreadable).
print_argv() {
    local program=$1
    [ -r "$SHELL_JSON" ] || return 0
    jq -j --arg key "$app" "$program" "$SHELL_JSON" 2>/dev/null || true
}

mapfile -d '' -t launch_prefix < <(print_argv '(.general.apps.launchPrefix // []) | .[] | select(type == "string") | ., "\u0000"')
mapfile -d '' -t selected < <(print_argv '(.general.apps[$key] // []) | .[] | select(type == "string") | ., "\u0000"')

if [ "${#selected[@]}" -eq 0 ]; then
    case "$app" in
    terminal) selected=("foot") ;;
    explorer) selected=("thunar") ;;
    audio) selected=("pwvucontrol") ;;
    playback) selected=("mpv") ;;
    browser)
        # Nexus leaves the browser empty for "System default"; xdg-open picks
        # the desktop's handler so the keybind still opens a browser.
        selected=("xdg-open" "about:blank")
        ;;
    esac
fi

exec "${launch_prefix[@]}" "${selected[@]}"
