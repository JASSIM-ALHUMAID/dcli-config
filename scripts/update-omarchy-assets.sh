#!/bin/bash
# Fetch omarchy's external theme assets and stage them where omarchy looks.
#
# Usage: update-omarchy-assets.sh [--status]   (default: sync)
#   --status   report only: no clone, no copy, no theme restage
#
# Still backgrounds, login intros and live loops are NOT in the omarchy
# checkout: upstream ships them as three separate packages into
# /usr/share/omarchy/themes. This machine uses a checkout and no OPR, so the
# equivalent is a user-local prefix at $ASSETS_PREFIX, exported to the session
# as OMARCHY_PACKAGED_THEMES_PATH (see shells/omarchy/hyprland.lua and
# switch-shell.sh). omarchy-theme-set copies <theme>/backgrounds from there
# into ~/.local/state/omarchy/current/theme on every restage.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1

# ── Registry ─────────────────────────────────────────────────────────────────
# name|repo|branch|destination under <theme>/backgrounds
ASSETS_PREFIX="$REAL_HOME/.local/share/omarchy-themes"
SRC_ROOT="$REAL_HOME/.local/src"
ASSET_RECORDS=(
    "backgrounds|https://github.com/omacom/omarchy-themes-backgrounds.git|master|backgrounds"
    "intros|https://github.com/omacom/omarchy-themes-intros.git|master|backgrounds/intros"
    "loops|https://github.com/omacom/omarchy-themes-loops.git|master|backgrounds/loops"
)
IMAGE_TYPES=(webp jpg jpeg png bmp gif)
STATUS_ONLY=0

# ── Sync ─────────────────────────────────────────────────────────────────────
report_asset() {
    local name="$1" dir="$2" branch="$3"
    if [ ! -d "$dir/.git" ]; then
        printf '%-12s not installed (%s)\n' "$name" "$dir"
        return 0
    fi
    printf '%-12s %s  %s\n' "$name" \
        "$(as_user git -C "$dir" rev-parse --abbrev-ref HEAD)" \
        "$(as_user git -C "$dir" log -1 --format='%h %s')"
}

sync_asset() {
    local name="$1" dir="$2" subdir="$3" theme_dir theme dest found
    local -a includes=() media_types find_expr=()
    case "$subdir" in
        backgrounds)
            media_types=("${IMAGE_TYPES[@]}")
            # intros/ and loops/ are managed by the other two repos; protect
            # them from this repo's --delete (the stills source has no such dirs).
            includes+=('--filter=P /intros/' '--filter=P /loops/')
            ;;
        backgrounds/intros | backgrounds/loops)
            media_types=(mp4)
            ;;
        *)
            echo "!! $name: unknown destination $subdir" >&2
            return 1
            ;;
    esac
    includes+=('--include=*/')
    for ext in "${media_types[@]}"; do includes+=("--include=*.$ext"); done
    includes+=('--exclude=*')
    for ext in "${media_types[@]}"; do
        [ "${#find_expr[@]}" -eq 0 ] || find_expr+=(-o)
        find_expr+=(-iname "*.$ext")
    done

    for theme_dir in "$dir"/*/; do
        [ -d "$theme_dir" ] || continue
        theme=${theme_dir%/}
        theme=${theme##*/}
        [ "$theme" = ".git" ] && continue
        # Repos also carry bin/ and .github/; only real theme dirs have media.
        found=$(find "$theme_dir" -maxdepth 1 -type f \( "${find_expr[@]}" \) -print -quit)
        [ -n "$found" ] || continue
        dest="$ASSETS_PREFIX/$theme/$subdir"
        # --delete keeps a removed upstream asset from lingering in the staged
        # theme; excluded files (e.g. hand-added notes) are left alone.
        as_user mkdir -p "$dest" || return 1
        as_user rsync -a --delete "${includes[@]}" "$theme_dir" "$dest/" || return 1
    done
}

restage_current_theme() {
    local theme_file="$REAL_HOME/.local/state/omarchy/current/theme.name"
    local theme staged src
    local -a includes=('--include=*/')
    if [ ! -s "$theme_file" ]; then
        echo ":: No current omarchy theme yet — assets stage on first theme set"
        return 0
    fi
    theme=$(as_user cat "$theme_file")
    src="$ASSETS_PREFIX/$theme/backgrounds"
    staged="$REAL_HOME/.local/state/omarchy/current/theme/backgrounds"
    if [ ! -d "$src" ]; then
        echo ":: No packaged assets for theme '$theme' — leaving the staged theme alone"
        return 0
    fi
    for ext in "${IMAGE_TYPES[@]}" mp4; do includes+=("--include=*.$ext"); done
    includes+=('--exclude=*')
    # Copy media straight into the staged (machine-local) theme. A full
    # omarchy-theme-refresh also retints every app and fails here on upstream's
    # missing browser-policy helper; staging is all the assets need.
    echo ":: Staging packaged media for '$theme' into $staged"
    as_user mkdir -p "$staged" || return 1
    as_user rsync -a "${includes[@]}" "$src/" "$staged/" || return 1
}

# ── Main ─────────────────────────────────────────────────────────────────────
for arg in "$@"; do
    case "$arg" in
        --status) STATUS_ONLY=1 ;;
        -h | --help)
            sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        -*)
            echo "!! unknown option: $arg" >&2
            exit 2
            ;;
        *)
            echo "!! unexpected argument: $arg" >&2
            exit 2
            ;;
    esac
done

for record in "${ASSET_RECORDS[@]}"; do
    IFS='|' read -r name repo branch subdir <<<"$record"
    dir="$SRC_ROOT/omarchy-themes-$name"
    if [ "$STATUS_ONLY" -eq 1 ]; then
        report_asset "$name" "$dir" "$branch"
        continue
    fi
    echo ":: $name: syncing $dir"
    clone_checkout "$dir" "$repo" "$branch" "omarchy-themes-$name" || exit 1
    fast_forward_pull "$dir" || exit 1
    sync_asset "$name" "$dir" "$subdir" || exit 1
done

if [ "$STATUS_ONLY" -eq 0 ]; then
    restage_current_theme || exit 1
    echo ":: omarchy theme assets ready at $ASSETS_PREFIX"
fi
