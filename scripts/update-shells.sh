#!/bin/bash
# Fast-forward every shell checkout in one go.
#
# Usage: update-shells.sh [--status] [name|all]      (default: all)
#   --status   report only: never run an updater, never pull
#
# Shells with their own update-*.sh are updated by delegating to it. The
# caelestia and ambxst forks are development checkouts — they are only ever
# reported on, never pulled. Reporting means branch, blocking tracked changes,
# untracked files and ahead/behind of @{u} after a `git fetch`. dms and
# noctalia are packages, so they are not listed. Exits non-zero on failure.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1

# ── Registry ─────────────────────────────────────────────────────────────────
# name|checkout|updater|owned. An updater of "-" means report only. "owned" is an
# optional space-separated list of tracked paths its updater rewrites itself and
# restores before every pull — dirt there is not local work (lib/hook-common.sh
# local_changes).
CHECKOUT_RECORDS=(
    "caelestia|${CAELESTIA_DEV:-$REAL_HOME/Projects/shell/real}|-"
    "ambxst|$REAL_HOME/.local/src/ambxst|-"
    "end4|$REAL_HOME/.local/share/dots-hyprland|update-end4.sh"
    "end4pc|$REAL_HOME/.local/share/end4-pC|update-end4pc.sh"
    "omarchy|$REAL_HOME/.local/share/omarchy|update-omarchy.sh"
    "xenon|$REAL_HOME/.local/share/xenon-shell|update-xenon.sh"
    "glyph|$REAL_HOME/.local/share/glyph-rice|update-glyph.sh|config/quickshell/glyph/settings/Rules.qml"
    "ryoku|$REAL_HOME/.local/share/ryoku-shell|update-ryoku.sh"
    "novae|$REAL_HOME/.local/share/novae/repo|update-novae.sh"
    # serpantinum is self-updating upstream (it stages releases itself); report only.
    "serpantinum|$REAL_HOME/.local/share/serpantinum|-"
    # nyx is the owner's own project checkout, not a fork that dcli pulls.
    "nyx|$REAL_HOME/Projects/nyx|-"
)
# end4pc gets no owned paths: its fork (my-end4pc) now carries patch-end4pc.sh's
# rewrites as commits, so a dirty tree there is real work — and update-end4pc.sh
# runs `git checkout -- .`, which would silently discard it.
FETCH_TIMEOUT_SEC=30

# ── Status ───────────────────────────────────────────────────────────────────
# Prints one line for the checkout and returns 0; a failed fetch only marks the
# ahead/behind numbers as stale. "dirty" is the blocking count from
# local_changes (tracked, updater-owned paths excluded), so a checkout that
# update_one would accept never reads as dirty.
report_status() {
    local name="$1" dir="$2" owned="${3:-}" branch dirty untracked counts ahead behind stale=""
    if ! as_user git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
        printf '%-10s not installed (%s)\n' "$name" "$dir"
        return 0
    fi
    as_user env GIT_TERMINAL_PROMPT=0 timeout "$FETCH_TIMEOUT_SEC" \
        git -C "$dir" fetch --quiet >/dev/null 2>&1 || stale=" (fetch failed, may be stale)"
    branch=$(as_user git -C "$dir" rev-parse --abbrev-ref HEAD)
    local -a owned_paths=()
    read -r -a owned_paths <<<"$owned"
    dirty=$(local_changes "$dir" "${owned_paths[@]}" | wc -l)
    untracked=$(as_user git -C "$dir" status --porcelain | awk '/^\?\?/{n++} END{print n+0}')
    if counts=$(as_user git -C "$dir" rev-list --left-right --count 'HEAD...@{u}' 2>/dev/null); then
        read -r ahead behind <<<"$counts"
        printf '%-10s %s  dirty:%s  untracked:%s  ahead:%s  behind:%s%s\n' \
            "$name" "$branch" "$dirty" "$untracked" "$ahead" "$behind" "$stale"
    else
        printf '%-10s %s  dirty:%s  untracked:%s  (no upstream)%s\n' \
            "$name" "$branch" "$dirty" "$untracked" "$stale"
    fi
}

# ── Update ───────────────────────────────────────────────────────────────────
# Returns 0 if the checkout is now as current as its updater can make it.
update_one() {
    local name="$1" dir="$2" updater="$3" owned="${4:-}" changes
    if [ "$updater" = "-" ]; then
        echo ":: $name: development fork — reporting only, never pulled"
        return 0
    fi
    if [ ! -d "$dir/.git" ]; then
        echo ":: $name: not installed — run setup-${updater#update-}"
        return 0
    fi
    local -a owned_paths=()
    read -r -a owned_paths <<<"$owned"
    changes=$(local_changes "$dir" "${owned_paths[@]}") || {
        echo "!! $name: cannot read git status — refusing to pull" >&2
        return 1
    }
    if [ -n "$changes" ]; then
        echo "!! $name: tracked local changes the updater will not restore — refusing to pull" >&2
        printf '%s\n' "$changes" | sed 's/^/     /' >&2
        return 1
    fi
    echo ":: $name: running $updater"
    bash "$SCRIPT_DIR/$updater"
}

in_list() {
    local want="$1" item
    shift
    for item in "$@"; do [ "$item" = "$want" ] && return 0; done
    return 1
}

# ── Main ─────────────────────────────────────────────────────────────────────
status_only=false
target=all
for arg in "$@"; do
    case "$arg" in
        --status) status_only=true ;;
        -h | --help)
            sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        -*)
            echo "!! unknown option: $arg" >&2
            exit 2
            ;;
        *) target="$arg" ;;
    esac
done

names=()
for record in "${CHECKOUT_RECORDS[@]}"; do names+=("${record%%|*}"); done
if [ "$target" != all ] && ! in_list "$target" "${names[@]}"; then
    echo "!! unknown shell '$target' — expected one of: all ${names[*]}" >&2
    exit 2
fi

failures=0
for record in "${CHECKOUT_RECORDS[@]}"; do
    IFS='|' read -r name dir updater owned <<<"$record"
    if [ "$target" != all ] && [ "$target" != "$name" ]; then continue; fi
    if ! $status_only; then
        update_one "$name" "$dir" "$updater" "$owned" || failures=$((failures + 1))
    fi
    report_status "$name" "$dir" "$owned"
done

if [ "$failures" -gt 0 ]; then
    echo "!! $failures shell update(s) failed" >&2
    exit 1
fi
