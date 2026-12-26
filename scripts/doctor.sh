#!/bin/bash
# Read-only health check for this dcli setup. Never mutates anything.
# Usage: doctor.sh [--versions]
#   (none)      one "ok/WARN/FAIL/info  <check>" line per check, summary last;
#               exits non-zero if any check FAILed
#   --versions  print the stack versions as a markdown table (paste into
#               AGENTS.md → Stack) and exit
#
# Hyprland-dependent checks degrade to WARN outside a Hyprland session, so the
# script is usable from a TTY or ssh too.

set -u

# ── Constants ────────────────────────────────────────────────────────────────
SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
REPO_DIR=$(dirname "$SCRIPT_DIR")
DOTFILES="$REPO_DIR/dotfiles"
CONFIG_DIR="$HOME/.config"
SHELLCHECK="${SHELLCHECK:-$HOME/.local/bin/shellcheck}"
DCLI_DRY_RUN_TIMEOUT_SECS=120

# Per-shell checkouts: path|what. Branches are reported, never asserted — the
# fork branches are in flux.
CHECKOUTS=(
    "$HOME/Projects/shell/real|caelestia fork workspace"
    "$HOME/.local/src/ambxst|ambxst"
    "$HOME/.local/share/dots-hyprland|end4"
    "$HOME/.local/share/end4-pC|end4pc"
    "$HOME/.local/share/omarchy|omarchy"
    "$HOME/.local/share/xenon-shell|xenon"
    "$HOME/.local/share/glyph-rice|glyph"
    "$HOME/.local/share/ryoku-shell|ryoku"
    "$HOME/.local/share/novae/repo|novae"
    "$HOME/.local/share/serpantinum|serpantinum"
    "$HOME/Projects/nyx|nyx"
)
# ~/.config symlinks the shells' own launchers resolve through.
SHELL_LINKS=(caelestia quickshell/caelestia quickshell/ii quickshell/end4-pC quickshell/xenon
    quickshell/glyph quickshell/rice quickshell/shell quickshell/hub quickshell/ryostore
    matugen matugen-end4)

# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

# shellcheck source=lib/grub-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/grub-common.sh" || exit 1
# shellcheck source=lib/sddm-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/sddm-common.sh" || exit 1
# shellcheck source=lib/terminal-theme.sh disable=SC1091
. "$SCRIPT_DIR/lib/terminal-theme.sh" || exit 1

# ── Output ───────────────────────────────────────────────────────────────────
fail_count=0
warn_count=0
ok() { printf 'ok    %s\n' "$1"; }
info() { printf 'info  %s\n' "$1"; }
warn() { printf 'WARN  %s\n' "$1"; warn_count=$((warn_count + 1)); }
fail() { printf 'FAIL  %s\n' "$1"; fail_count=$((fail_count + 1)); }

# NB: `pacman -Qq <name>` is NOT a name test — it resolves Provides too (see
# post-update.sh). Match the literal installed package name.
installed_name() { pacman -Qq 2>/dev/null | grep -qx "$1"; }
pkg_version() { pacman -Q "$1" 2>/dev/null | awk '{print $2}'; }

# ── --versions ───────────────────────────────────────────────────────────────
print_versions() {
    local provider=quickshell-git
    installed_name quickshell-git || provider=quickshell
    local hypr nodev sc
    hypr=$(hyprctl version 2>/dev/null | sed -n 's/^Hyprland \([0-9.]*\).*/\1/p' | head -n1)
    nodev=$(node --version 2>/dev/null)
    sc=$("$SHELLCHECK" --version 2>/dev/null | sed -n 's/^version: //p')
    echo '| Layer | Version | Pinned by |'
    echo '| --- | --- | --- |'
    printf '| dcli | %s | `dcli --version` |\n' "$(dcli --version 2>/dev/null | awk '{print $NF}')"
    printf '| Bash | %s | `#!/bin/bash` scripts |\n' "${BASH_VERSION%%(*}"
    printf '| Hyprland | %s | `hyprctl version` |\n' "${hypr:-n/a}"
    printf '| qt6-base | %s | `pacman -Q qt6-base` |\n' "$(pkg_version qt6-base)"
    printf '| %s (provider) | %s | `pacman -Q %s` |\n' "$provider" "$(pkg_version "$provider")" "$provider"
    printf '| noctalia | %s | `pacman -Q noctalia` |\n' "$(pkg_version noctalia)"
    printf '| dux-shell | %s | `pacman -Q dux-shell` |\n' "$(pkg_version dux-shell)"
    printf '| fuzzel | %s | `pacman -Q fuzzel` |\n' "$(pkg_version fuzzel)"
    printf '| jq / git / paru | %s / %s / %s | script dependencies |\n' \
        "$(pkg_version jq)" "$(pkg_version git)" "$(pkg_version paru)"
    printf '| shellcheck | %s (`~/.local/bin`) | lint gate |\n' "${sc:-n/a}"
    printf '| Node | %s | docs build only (`devfiles/`) |\n' "${nodev#v}"
}

if [ "${1:-}" = --versions ]; then
    print_versions
    exit 0
fi
if [ $# -gt 0 ]; then
    echo "Usage: doctor.sh [--versions]" >&2
    exit 2
fi

# ── packages ─────────────────────────────────────────────────────────────────
check_dcli_sync() {
    local out count
    if ! command -v dcli >/dev/null 2>&1; then
        fail "dcli sync --dry-run: dcli not installed"
        return
    fi
    if ! out=$(timeout "$DCLI_DRY_RUN_TIMEOUT_SECS" dcli sync --dry-run 2>&1); then
        fail "dcli sync --dry-run: command failed"
        return
    fi
    count=$(sed -n 's/^Packages to install: *\([0-9][0-9]*\).*/\1/p' <<<"$out" | head -n1)
    if [ -z "$count" ] || [ "$count" = 0 ]; then
        ok "dcli sync --dry-run: nothing to install"
    else
        fail "dcli sync --dry-run: $count package(s) to install: $(sed -n '/^Packages to install:$/,/^$/p' <<<"$out" | sed '1d;/^$/d' | tr -d ' ' | paste -sd, -)"
    fi
}

check_quickshell_provider() {
    local present=()
    installed_name quickshell && present+=(quickshell)
    installed_name quickshell-git && present+=(quickshell-git)
    case "${#present[@]}" in
    1) ok "quickshell provider: exactly one (${present[0]} $(pkg_version "${present[0]}"))" ;;
    0) fail "quickshell provider: none installed" ;;
    *) fail "quickshell provider: both ${present[*]} installed" ;;
    esac
    if command -v qs >/dev/null 2>&1; then
        if qs --private-check-compat >/dev/null 2>&1; then
            ok "qs --private-check-compat"
        else
            fail "qs --private-check-compat: Qt private-ABI mismatch (rebuild quickshell-git)"
        fi
    else
        fail "qs --private-check-compat: qs not on PATH"
    fi
    if installed_name noctalia-qs; then
        fail "noctalia-qs installed (it displaces the real quickshell provider)"
    else
        ok "noctalia-qs absent"
    fi
}

# ── hyprland ─────────────────────────────────────────────────────────────────
check_hypr_errors() {
    local errs
    if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        warn "hyprctl configerrors: skipped (no HYPRLAND_INSTANCE_SIGNATURE)"
        return
    fi
    if ! errs=$(hyprctl configerrors 2>&1); then
        fail "hyprctl configerrors: hyprctl failed"
    elif [ -n "$(tr -d '[:space:]' <<<"$errs")" ]; then
        fail "hyprctl configerrors: $(head -n1 <<<"$errs")"
    else
        ok "hyprctl configerrors: empty"
    fi
}

check_active_shell() {
    local cur config
    cur=$(current_shell)
    if ! printf '%s\n' "${KNOWN[@]}" | grep -qx "$cur"; then
        fail "active.conf: '$cur' is not a registry shell (${KNOWN[*]})"
        return
    fi
    config=$(shell_config_path "$cur")
    if [ -f "$config" ]; then
        ok "active.conf: $cur ($config)"
    else
        fail "active.conf: $cur but $config is missing"
    fi
}

# ── links ────────────────────────────────────────────────────────────────────
check_dotfile_links() {
    local targets_line targets name src dst
    targets_line=$(sed -n 's/^TARGETS=(\(.*\))$/\1/p' "$SCRIPT_DIR/link-dotfiles.sh")
    if [ -z "$targets_line" ]; then
        fail "link-dotfiles.sh TARGETS not found"
        return
    fi
    # shellcheck disable=SC2206  # intentional word split of the array literal
    targets=($targets_line)
    for name in "${targets[@]}"; do
        src="$DOTFILES/$name"
        dst="$CONFIG_DIR/$name"
        if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
            ok "link ~/.config/$name -> dotfiles/$name"
        else
            fail "link ~/.config/$name is not a symlink to dotfiles/$name (run link-dotfiles.sh)"
        fi
    done
}

check_shell_links() {
    local rel
    for rel in "${SHELL_LINKS[@]}"; do
        if [ -L "$CONFIG_DIR/$rel" ] && [ -e "$CONFIG_DIR/$rel" ]; then
            ok "link ~/.config/$rel -> $(readlink -f "$CONFIG_DIR/$rel")"
        elif [ -L "$CONFIG_DIR/$rel" ]; then
            fail "link ~/.config/$rel is dangling"
        else
            fail "\$HOME/.config/$rel is not a symlink"
        fi
    done
}

# ── caelestia / novae variant ───────────────────────────────────────────────
# Both are the Quickshell config "caelestia": one identity, swapped by
# switch-shell.sh (lib/shell-common.sh:activate_shell_variant). The link must be
# a symlink and must match active.conf, or the next login starts the wrong shell.
check_caelestia_variant() {
    local cur target want
    # An install from novae's own installer (or the old caelestia-shell package)
    # is inert: quickshell reads XDG_CONFIG_HOME first. Flag it, do not remove it
    # — and check it before the early returns, since a real directory at the link
    # is exactly when the inert copy most needs explaining.
    if [ -f /etc/xdg/quickshell/caelestia/shell.qml ]; then
        warn "/etc/xdg/quickshell/caelestia is shadowed by the user-level QML (inert; no package owns it)"
    fi
    cur=$(current_shell) || return
    if [ -e "$CAELESTIA_QS_LINK" ] && [ ! -L "$CAELESTIA_QS_LINK" ]; then
        fail "$CAELESTIA_QS_LINK is a real directory, not the variant symlink (a fork installer wrote through it — run scripts/setup-novae.sh or switch-shell.sh caelestia)"
        return
    fi
    if [ ! -L "$CAELESTIA_QS_LINK" ]; then
        fail "$CAELESTIA_QS_LINK is missing (run scripts/setup-caelestia.sh)"
        return
    fi
    target=$(readlink -f "$CAELESTIA_QS_LINK")
    case "$cur" in
    caelestia) want=$(readlink -f "$CAELESTIA_FORK_QML") ;;
    novae) want=$(readlink -f "$NOVAE_QML") ;;
    *) want="" ;;
    esac
    if [ -n "$want" ] && [ "$target" != "$want" ]; then
        fail "caelestia identity points at $target but active shell is $cur"
    else
        ok "caelestia identity -> $target"
    fi
    # The settings link is the other half of the identity: a half-completed swap
    # would keep the other variant's shell.json while the QML is right.
    case "$cur" in
    caelestia | novae)
        want=$(variant_targets "$cur")
        want=${want#*|}
        if [ ! -L "$CAELESTIA_CONF_LINK" ] || [ "$(readlink -f "$CAELESTIA_CONF_LINK")" != "$(readlink -f "$want")" ]; then
            fail "$CAELESTIA_CONF_LINK does not point at $cur's settings dir ($want)"
        else
            ok "caelestia settings -> $want"
        fi
        ;;
    esac
}

# ── caelestia / novae plugin linkage ────────────────────────────────────────
# A system soname bump (sndio 1.10 -> 1.11 on 2026-11-23) leaves the user-built
# Caelestia plugin linking a library that no longer exists; the shell then dies
# on "Type ServiceLoader unavailable", with the real cause only in qs's log. ldd
# the chain here, before a launch has to fail. Both variants are checked: the
# inactive one would fail the next switch.
check_caelestia_linkage() {
    local name env qml root unresolved
    for name in caelestia novae; do
        env=$(variant_env "$name") || continue
        read -r qml _ <<<"$env"
        root="$qml/Caelestia"
        [ -d "$root/lib" ] || continue
        unresolved=$(
            find "$root" -name '*.so' -type f -print0 2>/dev/null |
                while IFS= read -r -d '' lib; do
                    ldd "$lib" 2>/dev/null |
                        sed -n 's/^[[:space:]]*\([^ ]* => not found\)$/\1/p'
                done | sort -u
        )
        if [ -z "$unresolved" ]; then
            ok "$name plugin: shared libraries resolve"
        else
            fail "$name plugin: $(echo "$unresolved" | tr '\n' ' ')— a soname bump orphaned a user-built link; rebuild the owning package (paru -S --rebuild <pkg>)"
        fi
    done
}

check_checkouts() {
    local entry dir what branch dirty
    for entry in "${CHECKOUTS[@]}"; do
        dir=${entry%%|*}
        what=${entry#*|}
        if [ ! -d "$dir" ]; then
            fail "checkout $what: $dir missing"
        elif ! git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
            fail "checkout $what: $dir is not a git repo"
        else
            branch=$(git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null)
            dirty=$(git -C "$dir" status --porcelain 2>/dev/null | wc -l)
            ok "checkout $what: $dir"
            info "$what on '$branch', $dirty dirty file(s)"
        fi
    done
}

# ── services ─────────────────────────────────────────────────────────────────
check_services() {
    local state
    state=$(systemctl --user is-enabled swaync.service 2>/dev/null)
    if [ "$state" = masked ]; then
        ok "swaync.service masked"
    else
        fail "swaync.service is '${state:-absent}', want masked"
    fi
    state=$(systemctl --user is-enabled dms.service 2>/dev/null)
    case "$state" in
    enabled | enabled-runtime | alias | linked)
        warn "dms.service is '$state': dux-shell's user unit would start DMS under every shell" ;;
    *) ok "dms.service not enabled (${state:-absent})" ;;
    esac
}

check_stray_backups() {
    local baks=()
    shopt -s nullglob
    baks=("$CONFIG_DIR"/*.bak-*)
    shopt -u nullglob
    if [ "${#baks[@]}" -eq 0 ]; then
        ok "no stray ~/.config/*.bak-*"
    else
        warn "${#baks[@]} stray ~/.config/*.bak-* (from link-dotfiles.sh): $(printf '%s ' "${baks[@]##*/}")"
    fi
}

# ── grub ─────────────────────────────────────────────────────────────────────
# Optional layer (modules/grub-theme.yaml): everything here is WARN, never FAIL.
check_grub() {
    local problems problem state installed_active cur
    problems=$(grub_integration_problems)
    if [ -z "$problems" ]; then
        ok "grub: helper, grub.d script, units and GRUB_THEME match the repo"
    else
        while IFS= read -r problem; do
            warn "grub: $problem"
        done <<<"$problems"
        info "grub: install or refresh with: $GRUB_INSTALL_COMMAND"
    fi
    state=$(systemctl is-enabled "$GRUB_PATH_UNIT" 2>/dev/null)
    if [ "$state" = enabled ]; then
        ok "grub: $GRUB_PATH_UNIT enabled"
    else
        warn "grub: $GRUB_PATH_UNIT is '${state:-absent}', want enabled"
    fi
    state=$(systemctl --user is-enabled "$GRUB_RENDER_PATH_UNIT" 2>/dev/null)
    if [ "$state" = enabled ]; then
        ok "grub: $GRUB_RENDER_PATH_UNIT (user) enabled — wallpaper changes re-render"
    else
        warn "grub: $GRUB_RENDER_PATH_UNIT (user) is '${state:-absent}', want enabled"
    fi
    if [ -r "$GRUB_THEMES_INSTALLED/active/$GRUB_ACTIVE_MARKER" ]; then
        installed_active=$(head -n1 "$GRUB_THEMES_INSTALLED/active/$GRUB_ACTIVE_MARKER")
        cur=$(current_shell)
        if [ "$installed_active" = "$cur" ]; then
            ok "grub: installed active theme follows the session ($cur)"
        else
            warn "grub: installed active theme is '$installed_active' but the session runs '$cur' (render pending? journalctl -u dcli-grub-theme)"
        fi
    else
        info "grub: no installed active theme yet"
    fi
}

# ── sddm ─────────────────────────────────────────────────────────────────────
# Optional layer (modules/sddm-theme.yaml): everything here is WARN, never FAIL.
check_sddm() {
    local problems problem state want current
    problems=$(sddm_integration_problems)
    if [ -z "$problems" ]; then
        ok "sddm: helper, units and one theme per shell match the repo"
    else
        while IFS= read -r problem; do
            warn "sddm: $problem"
        done <<<"$problems"
        info "sddm: install or refresh with: $SDDM_INSTALL_COMMAND"
        return
    fi
    state=$(systemctl is-enabled "$SDDM_PATH_UNIT" 2>/dev/null)
    if [ "$state" = enabled ]; then
        ok "sddm: $SDDM_PATH_UNIT enabled"
    else
        warn "sddm: $SDDM_PATH_UNIT is '${state:-absent}', want enabled"
    fi
    state=$(systemctl --user is-enabled "$SDDM_RENDER_PATH_UNIT" 2>/dev/null)
    if [ "$state" = enabled ]; then
        ok "sddm: $SDDM_RENDER_PATH_UNIT (user) enabled — wallpaper changes re-render"
    else
        warn "sddm: $SDDM_RENDER_PATH_UNIT (user) is '${state:-absent}', want enabled"
    fi
    current=$(sed -n 's/^Current=//p' "$SDDM_CONF_FILE" 2>/dev/null | head -n1)
    want=$(cat "$SDDM_STAGING_DIR/active" 2>/dev/null)
    if [ -n "$want" ] && [ "$current" = "$SDDM_THEME_PREFIX$want" ]; then
        ok "sddm: login screen wears $current (mode: $(sddm_mode))"
    else
        warn "sddm: Current='${current:-none}' but the render staged '${want:-nothing}' (journalctl -u dcli-sddm-theme)"
    fi
}

# ── terminal theme ───────────────────────────────────────────────────────────
# Prompt and fastfetch follow the active shell (docs/ARCHITECTURE.md). WARN only:
# a shell whose checkout is not installed simply keeps the previous config.
check_terminal_theme() {
    local cur tool link want worn theme theme_target wears="" id env candidate flag selected
    cur=$(current_shell) || return
    for tool in starship fastfetch; do
        if [ "$tool" = starship ]; then link="$STARSHIP_LINK"; else link="$FASTFETCH_LINK"; fi
        worn=$(readlink -m "$link")
        wears=""
        while read -r theme; do
            theme_target=$(TERMINAL_THEME="$theme" terminal_target "$tool" "$cur" 2>/dev/null || true)
            [ -n "$theme_target" ] && [ "$worn" = "$(readlink -m "$theme_target")" ] && wears=$theme
        done < <(terminal_themes)
        if [ -n "$wears" ] && [ -L "$link" ] && [ -e "$link" ]; then
            ok "terminal: $tool wears theme $wears"
            continue
        fi
        if ! want=$(terminal_target "$tool" "$cur"); then
            warn "terminal: no $tool config found for $cur (checkout not installed?)"
            continue
        fi
        if [ -L "$link" ] && [ "$worn" = "$(readlink -m "$want")" ] && [ -e "$link" ]; then
            # terminal_target resolves through the saved/one-shot channel, so
            # the match is the selected row, not necessarily the default.
            selected=$(terminal_variant_selected)
            [ -n "$selected" ] || selected=$(terminal_variant_default)
            flag=$(terminal_variant_field "$selected" flag) || flag=""
            ok "terminal: $tool follows $cur ($selected, ${flag:-default})"
            continue
        fi
        # One row per canonical id; the one-shot env marker and flag come from
        # the table, so a renamed alias cannot leave a stale probe behind here.
        for id in $(terminal_variant_list); do
            [ "$id" = theme ] && continue
            env=$(terminal_variant_field "$id" env) || continue
            [ -n "$env" ] || continue
            candidate=$(
                export "$env=1"
                terminal_target "$tool" "$cur" 2>/dev/null || true
            )
            [ -n "$candidate" ] || continue
            if [ -L "$link" ] && [ "$worn" = "$(readlink -m "$candidate")" ] && [ -e "$link" ]; then
                flag=$(terminal_variant_field "$id" flag) || flag=""
                ok "terminal: $tool follows $cur ($id, ${flag:-default})"
                continue 2
            fi
        done
        warn "terminal: ${link/#$HOME/\~} is not $cur's $tool config (run apply-terminal-theme.sh $cur)"
    done
}

# Live art fails quietly by design: fish discards the painter's output and keeps
# showing the old picture, so a broken generator or a missing Pillow shows up
# only here. paint.log summary lines are "<ISO time> <theme> <request> failed:
# <reason>" (scripts/terminal-art/paint.py); one at or after the current
# generation's paint means the art on screen is not the art the theme wants.
check_live_art() {
    local live theme log failure="" failed_at painted_at=0 expires=""
    live=$(terminal_live_art "$FASTFETCH_LINK") || return 0
    theme=${live##*/}
    log="${live%/*}/paint.log"
    if ! python3 -c 'import PIL' >/dev/null 2>&1; then
        warn "terminal: live art for $theme needs python3 with Pillow (python-pillow; run dcli sync)"
        return
    fi
    [ -f "$live/kind" ] && painted_at=$(stat -c %Y "$live/kind")
    [ -r "$log" ] && failure=$(grep -E "^[^ ]+ $theme (still|next) failed: " "$log" | tail -n1)
    if [ -n "$failure" ]; then
        failed_at=$(date -d "${failure%% *}" +%s 2>/dev/null || echo 0)
        if [ "$failed_at" -ge "$painted_at" ]; then
            warn "terminal: live art for $theme failed: ${failure#*failed: } (${log/#$HOME/\~})"
            return
        fi
    fi
    [ -r "$live/expires" ] && IFS= read -r expires <"$live/expires"
    if [ ! -f "$live/logo.png" ]; then
        warn "terminal: live art for $theme is not painted yet (run paint-terminal-art.sh --still)"
    elif ! [[ "$expires" =~ ^[0-9]+$ ]] || [ "$expires" -le "$(date +%s)" ]; then
        info "terminal: live art for $theme has expired; the next terminal repaints it"
    else
        ok "terminal: live art for $theme is current"
    fi
}

check_dcli_sync
check_quickshell_provider
check_hypr_errors
check_active_shell
check_dotfile_links
check_shell_links
check_caelestia_variant
check_caelestia_linkage
check_checkouts
check_services
check_stray_backups
check_grub
check_sddm
check_terminal_theme
check_live_art

# ── Summary ──────────────────────────────────────────────────────────────────
echo
if [ "$fail_count" -gt 0 ]; then
    printf 'doctor: %s FAIL, %s WARN\n' "$fail_count" "$warn_count"
    exit 1
fi
printf 'doctor: healthy (%s WARN)\n' "$warn_count"
