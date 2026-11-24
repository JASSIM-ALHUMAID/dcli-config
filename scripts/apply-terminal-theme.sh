#!/bin/bash
# Point ~/.config/starship.toml and ~/.config/fastfetch at the given shell's
# prompt and system-info configs (resolution and rendering: lib/terminal-theme.sh).
# Called by switch-shell.sh on every shell change; also runnable by hand:
#   apply-terminal-theme.sh [--dry-run] [--theme <name>|--pixel|--main|--alt|--legacy|--upstream] <shell>
#   apply-terminal-theme.sh --refresh
#   apply-terminal-theme.sh --use <id|alias|theme:<name>>
# Every flag, alias, one-shot env and saved state file comes from the variant
# table in lib/terminal-variants.sh; --alt-v2 and --alt-v3 are old aliases for
# main and pixel. --main / --use main clear every saved choice and return to the
# default; --use upstream saves a real bypass, since main now covers every shell.
# --theme <name> wears a shell-independent theme until the next switch;
# --use theme:<name> makes it the standing choice. A one-shot flag beats a saved
# choice; an unknown theme is a usage error and changes nothing.
# --refresh re-renders whatever the links currently wear when the shell's
# palette changed (a new wallpaper recolours a Material You shell mid-session);
# it never moves a link. fish_greeting runs it in the background.
#
# A symlink is simply retargeted. A real file or directory at either path is
# the user's own and is moved aside to <path>.bak-<timestamp> first, never
# deleted. A shell whose config cannot be found (checkout not installed) or
# rendered leaves that link exactly as it was and says so — a switch must never
# end up with a broken prompt.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1
# shellcheck source=lib/wallpaper.sh disable=SC1091
. "$SCRIPT_DIR/lib/wallpaper.sh" || exit 1
# shellcheck source=lib/palette.sh disable=SC1091
. "$SCRIPT_DIR/lib/palette.sh" || exit 1
# shellcheck source=lib/terminal-theme.sh disable=SC1091
. "$SCRIPT_DIR/lib/terminal-theme.sh" || exit 1

EXIT_USAGE=2
THEME_USE_PREFIX="theme:"

# ── Table-backed vocabulary ───────────────────────────────────────────────────
# One flag per row plus its flag-shaped aliases; state files include the old
# prefer-* aliases so a superseded choice is cleared too. A row without an env
# (main) is still a one-shot: its TERMINAL_* alias marks that channel.
declare -A FLAG_ENV=()
oneshot_flags=()
all_state_files=()
use_aliases=()
theme_option_flag=$(terminal_variant_field theme flag) || exit 1

oneshot_env_for() { # <id>: the one-shot env marker for a row
    local id="$1" env alias
    env=$(terminal_variant_field "$id" env) || return 1
    [ -n "$env" ] && { printf '%s\n' "$env"; return 0; }
    for alias in $(terminal_variant_field "$id" aliases); do
        case "$alias" in
            TERMINAL_*) printf '%s\n' "$alias"; return 0 ;;
        esac
    done
    return 1
}

for id in $(terminal_variant_list); do
    flag=$(terminal_variant_field "$id" flag) || exit 1
    state=$(terminal_variant_field "$id" state) || exit 1
    env=$(oneshot_env_for "$id") || env=""
    [ -n "$state" ] && all_state_files+=("$TERMINAL_STATE_DIR/$state")
    if [ "$id" != theme ] && [ -n "$flag" ] && [ -n "$env" ]; then
        FLAG_ENV[$flag]=$env
        oneshot_flags+=("$flag")
    fi
    for alias in $(terminal_variant_field "$id" aliases); do
        use_aliases+=("$alias")
        case "$alias" in
            --*)
                if [ "$id" != theme ] && [ -n "$env" ]; then
                    FLAG_ENV[$alias]=$env
                    oneshot_flags+=("$alias")
                fi
                ;;
            prefer-*) all_state_files+=("$TERMINAL_STATE_DIR/$alias") ;;
        esac
    done
done
oneshot_flags_text=$(IFS='|'; printf '%s' "${oneshot_flags[*]}")
use_aliases_text=$(IFS=' '; printf '%s' "${use_aliases[*]}")

# usage() is reachable mid-parse (an unknown flag), so the shell list it prints
# must be loaded before the argument loop, not after it.
load_registry || exit 1

usage() {
    echo "usage: apply-terminal-theme.sh [--dry-run] [$theme_option_flag <name>|$oneshot_flags_text] <${KNOWN[*]// /|}> | --refresh | --use <id|alias>" >&2
    echo "variants: $(terminal_variant_list | tr '\n' ' ')(aliases: $use_aliases_text)" >&2
    echo "themes: $(terminal_themes | tr '\n' ' ')" >&2
}

# require_theme <name>: exits with usage when it is not an installed theme.
require_theme() {
    terminal_theme_exists "$1" && return 0
    echo "!! terminal: unknown theme '$1'" >&2
    usage
    exit "$EXIT_USAGE"
}

# clear_state_except <kept path>: keep one saved file (empty clears everything).
clear_state_except() {
    local keep="${1:-}" file
    mkdir -p "$TERMINAL_STATE_DIR" || return 1
    for file in "${all_state_files[@]}"; do
        [ "$file" = "$keep" ] || rm -f "$file" || return 1
    done
}

dry_run=0
refresh=0
use=""
theme_flag=""
theme_flag_given=0
oneshot=0
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) dry_run=1 ;;
        "$theme_option_flag")
            theme_flag="${2:-}"
            theme_flag_given=1
            shift $(($# > 1 ? 1 : 0))
            ;;
        --refresh) refresh=1 ;;
        --use)
            use="${2:-}"
            shift || true
            ;;
        --*)
            env=${FLAG_ENV[$1]:-}
            if [ -z "$env" ]; then
                usage
                exit "$EXIT_USAGE"
            fi
            export "$env=1"
            oneshot=1
            ;;
        *) break ;;
    esac
    shift
done
if [ "$theme_flag_given" = 1 ]; then
    require_theme "$theme_flag"
    export TERMINAL_THEME="$theme_flag"
fi
# Warn once here about a vanished saved theme, but only when the call could
# consult it: an explicit one-shot, --theme or --use makes the saved name moot.
if [ "$theme_flag_given" = 0 ] && [ "$oneshot" = 0 ] && [ -z "$use" ]; then
    terminal_theme_choice >/dev/null
fi

# ── Standing choice ──────────────────────────────────────────────────────────
set_standing() { # <canonical id>
    local id="$1" state keep="" default
    default=$(terminal_variant_default) || return 1
    if [ "$id" != "$default" ]; then
        state=$(terminal_variant_field "$id" state) || return 1
        [ -n "$state" ] || return 1
        keep="$TERMINAL_STATE_DIR/$state"
    fi
    clear_state_except "$keep" || return 1
    [ -z "$keep" ] || : >"$keep" || return 1
    echo ":: terminal: wearing the ${id} configs from now on"
    running=$(current_shell) || exit 0
    exec "$0" "$running"
}

if [ -n "$use" ]; then
    case "$use" in
        "$THEME_USE_PREFIX"*)
            use_theme="${use#"$THEME_USE_PREFIX"}"
            require_theme "$use_theme"
            mkdir -p "$TERMINAL_STATE_DIR" || exit 1
            # Atomic, so a terminal opening mid-write never reads half a name.
            theme_file="$TERMINAL_STATE_DIR/$(terminal_variant_field theme state)"
            printf '%s\n' "$use_theme" >"$theme_file.tmp" && mv -f "$theme_file.tmp" "$theme_file" || exit 1
            clear_state_except "$theme_file" || exit 1
            echo ":: terminal: wearing the ${use_theme} theme from now on"
            running=$(current_shell) || exit 0
            exec "$0" "$running"
            ;;
        *)
            id=$(terminal_variant_resolve "$use") || { usage; exit "$EXIT_USAGE"; }
            # A bare "theme" token has no name; only "theme:<name>" is usable.
            if [ "$id" = theme ]; then
                usage
                exit "$EXIT_USAGE"
            fi
            set_standing "$id" || exit 1
            ;;
    esac
fi

# ── Refresh ──────────────────────────────────────────────────────────────────
# Re-render only what is worn: a link into the render tree names its template.
render_id_for() { # <render-prefix>: the row that renders under that prefix
    local prefix="$1" id alias
    for id in $(terminal_variant_list); do
        [ "$(terminal_variant_field "$id" render-prefix)" = "$prefix" ] && {
            printf '%s\n' "$id"
            return 0
        }
        for alias in $(terminal_variant_field "$id" aliases); do
            [ "$alias" = "$prefix" ] && { printf '%s\n' "$id"; return 0; }
        done
    done
    return 1
}

if [ "$refresh" = 1 ]; then
    shell_name=$(current_shell) || exit 0
    status=0
    for tool in starship fastfetch; do
        case "$tool" in
            starship) link=$STARSHIP_LINK ;;
            fastfetch) link=$FASTFETCH_LINK ;;
        esac
        worn=$(readlink -m "$link")
        case "$worn" in "$TERMINAL_RENDER_DIR"/*) ;; *) continue ;; esac
        rel="${worn#"$TERMINAL_RENDER_DIR"/}"
        id=$(render_id_for "${rel%%/*}") || continue
        # The second component is the shell whose palette re-renders the
        # template; for a theme render it names the theme instead, and the
        # running shell's palette still applies.
        render_shell=$(terminal_variant_render_shell "$worn") || continue
        case "$tool" in
            starship) suffix=starship.toml ;;
            fastfetch) suffix=fastfetch ;;
        esac
        palette_shell=$render_shell
        if [ "$id" = theme ]; then
            template="$TERMINAL_THEMES_DIR/$render_shell/$suffix"
            palette_shell=$shell_name
        else
            pair=$(terminal_variant_source "$id" "$tool" "$render_shell") || continue
            template=${pair%%$'\t'*}
        fi
        [ -e "$template" ] || continue
        # Write to the path the link already wears: an old alt-v3/alt-v2 render
        # prefix resolves to a new source path, but --refresh never moves links.
        terminal_render "$palette_shell" "$template" "$worn" >/dev/null || status=1
    done
    exit "$status"
fi

shell_name="${1:-}"
if ! printf '%s\n' "${KNOWN[@]}" | grep -qx -- "$shell_name"; then
    usage
    exit "$EXIT_USAGE"
fi

# ── Apply ────────────────────────────────────────────────────────────────────
status=0
link_tool() {
    local tool="$1" dst="$2" src target policy=backup
    if ! src=$(terminal_source "$tool" "$shell_name"); then
        echo "!! $tool: no config found for $shell_name — leaving ${dst/#$HOME/\~} as is" >&2
        status=1
        return 0
    fi
    target=$(terminal_target "$tool" "$shell_name")
    if [ "$dry_run" = 1 ]; then
        if terminal_is_template "$src"; then
            echo "would render ${src#"$TERMINAL_DOTFILES_DIR"/} with $shell_name's palette"
        fi
        echo "would link ${dst/#$HOME/\~} -> $target"
        return 0
    fi
    if terminal_is_template "$src"; then
        terminal_render "$shell_name" "$src" || { status=1; return 0; }
    elif [ "$tool" = fastfetch ]; then
        terminal_compose_fastfetch "$shell_name" || { status=1; return 0; }
    fi
    [ -L "$dst" ] && policy=force
    ensure_symlink "$target" "$dst" "$policy" || status=1
}

link_tool starship "$STARSHIP_LINK"
link_tool fastfetch "$FASTFETCH_LINK"
exit "$status"
