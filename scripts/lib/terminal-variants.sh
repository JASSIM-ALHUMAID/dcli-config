#!/bin/bash
# The one declarative table for terminal prompt/greeting variants. A rename is
# one row plus a directory move; callers only ever pass ids through the interface
# below, so no flag, state file, rank or path is spelled out outside this file.
# Sourced after (not by) lib/terminal-theme.sh; callers own `set -euo pipefail`.

TERMINAL_VARIANT_LIB_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
TERMINAL_DOTFILES_DIR="${TERMINAL_DOTFILES_DIR:-$(readlink -f "$TERMINAL_VARIANT_LIB_DIR/../../dotfiles/terminal")}"
TERMINAL_STATE_DIR="${TERMINAL_STATE_DIR:-$(readlink -f "$TERMINAL_VARIANT_LIB_DIR/../../state")/terminal}"
TERMINAL_RENDER_DIR="${TERMINAL_RENDER_DIR:-$TERMINAL_STATE_DIR/render}"

# ── Table ──────────────────────────────────────────────────────────────────────
# id|dir|flag|env|state|rank|prompt-from|render-prefix|aliases
# Lower rank wins inside a channel. An empty dir is the bare shell directory;
# an empty env/state marks the default (main). Aliases are space-separated and
# are consumed only by terminal_variant_resolve.
TERMINAL_VARIANT_ROWS=(
  "upstream||--upstream|TERMINAL_PREFER_UPSTREAM|prefer-upstream|0|||"
  "theme|_themes|--theme|TERMINAL_THEME|theme|10||theme|theme:"
  "pixel|_pixel|--pixel|TERMINAL_PREFER_PIXEL|prefer-pixel|20|main|pixel|alt-v3 --alt-v3 prefer-alt-v3 TERMINAL_PREFER_ALT_V3"
  "main||--main|||30||main|alt-v2 --alt-v2 prefer-alt-v2 TERMINAL_PREFER_ALT_V2"
  "alt|_alt|--alt|TERMINAL_PREFER_ALT|prefer-alt|40||alt|"
  "legacy|_legacy|--legacy|TERMINAL_PREFER_LEGACY|prefer-legacy|50||legacy|"
)

# Caelestia and its cykler fork wear the alt dashboard as their main greeting.
# Each shell's dashboard lives in its own _alt dir so it can carry that shell's
# own 640 px logo; the render identity stays under main/, so --refresh maps the
# rendered path back to the right shell.
# variant|shell|source-rel|render-as
TERMINAL_VARIANT_OVERRIDES=(
  "main|caelestia|_alt/caelestia|main/caelestia"
  "main|cykler|_alt/cykler|main/cykler"
)

# ── Interface ──────────────────────────────────────────────────────────────────
terminal_variant_list() {
  local row ids=""
  for row in "${TERMINAL_VARIANT_ROWS[@]}"; do
    ids+="${ids:+ }${row%%|*}"
  done
  printf '%s\n' "$ids"
}

terminal_variant_resolve() {
  local token="$1" row id flag env state a
  [ -n "$token" ] || return 1
  for row in "${TERMINAL_VARIANT_ROWS[@]}"; do
    [ "${row%%|*}" = "$token" ] && { printf '%s\n' "$token"; return 0; }
  done
  case "$token" in theme:*) printf '%s\n' theme; return 0 ;; esac
  local -a aliases=()
  for row in "${TERMINAL_VARIANT_ROWS[@]}"; do
    IFS='|' read -r id _dir flag env state _rank _prompt _render _aliases <<<"$row"
    if [ "$flag" = "$token" ] || [ "$env" = "$token" ] || [ "$state" = "$token" ]; then
      printf '%s\n' "$id"
      return 0
    fi
    read -r -a aliases <<<"$_aliases"
    for a in "${aliases[@]}"; do
      if [ "$a" = "$token" ]; then
        printf '%s\n' "$id"
        return 0
      fi
    done
  done
  return 1
}

terminal_variant_field() {
  local id="$1" field="$2" idx row
  case "$field" in
    dir) idx=1 ;; flag) idx=2 ;; env) idx=3 ;; state) idx=4 ;; rank) idx=5 ;;
    prompt-from) idx=6 ;; render-prefix) idx=7 ;; aliases) idx=8 ;;
    *) return 1 ;;
  esac
  id=$(terminal_variant_resolve "$id") || return 1
  local -a parts=()
  for row in "${TERMINAL_VARIANT_ROWS[@]}"; do
    if [ "${row%%|*}" = "$id" ]; then
      # read drops trailing empty fields; the sentinel keeps every index bound.
      IFS='|' read -r -a parts <<<"$row|"
      printf '%s\n' "${parts[idx]-}"
      return 0
    fi
  done
  return 1
}

# A theme name is validated here, not through terminal_theme_exists: this module
# is sourced by terminal-theme.sh, so calling back into it would be circular.
# Only --quiet is silent; the loud path warns whenever the name is unusable.
terminal_variant_theme_name() {
  local quiet=0 name="" origin
  [ "${1:-}" = --quiet ] && quiet=1
  if [ -n "${TERMINAL_THEME:-}" ]; then
    name=$TERMINAL_THEME origin="unknown theme '$TERMINAL_THEME'"
  elif [ -e "$TERMINAL_STATE_DIR/theme" ]; then
    IFS= read -r name <"$TERMINAL_STATE_DIR/theme" || true
    name=${name//[[:space:]]/}
    origin="saved theme '$name' no longer exists"
  else
    return 0
  fi
  [ -n "$name" ] || return 0
  case "$name" in .* | */*)
    if [ "$quiet" = 0 ]; then echo "!! terminal: $origin — ignoring it" >&2; fi
    return 0
    ;;
  esac
  if [ -f "$TERMINAL_DOTFILES_DIR/_themes/$name/starship.toml" ] &&
    [ -f "$TERMINAL_DOTFILES_DIR/_themes/$name/fastfetch/config.jsonc" ]; then
    printf '%s\n' "$name"
  elif [ "$quiet" = 0 ]; then
    echo "!! terminal: $origin — ignoring it" >&2
  fi
}

# A saved theme whose templates are gone must not survive into selection; both
# channels and both kinds of alias token share this one validation gate.
terminal_variant__usable() {
  [ "$1" != theme ] || [ -n "$(terminal_variant_theme_name --quiet)" ]
}

# Two steps: pick the channel (one-shot env beats saved state beats default),
# then pick the lowest rank inside that channel. Aliases normalize through
# terminal_variant_resolve, the only place that knows them.
terminal_variant_selected() {
  local row id env state aliases a cand rank _dir _flag _prompt _render
  local -a oneshot=() saved=() pool=() alias_list=()
  for row in "${TERMINAL_VARIANT_ROWS[@]}"; do
    IFS='|' read -r id _dir _flag env state rank _prompt _render aliases <<<"$row"
    if terminal_variant__usable "$id" && [ -n "$env" ] && [ -n "${!env:-}" ]; then
      oneshot+=("$id:$rank")
    fi
    if terminal_variant__usable "$id" && [ -n "$state" ] && [ -e "$TERMINAL_STATE_DIR/$state" ]; then
      saved+=("$id:$rank")
    fi
    read -r -a alias_list <<<"$aliases"
    for a in "${alias_list[@]}"; do
      case "$a" in
        TERMINAL_*)
          [ -n "${!a:-}" ] || continue
          cand=$(terminal_variant_resolve "$a") || continue
          terminal_variant__usable "$cand" || continue
          oneshot+=("$cand:$(terminal_variant_field "$cand" rank)")
          ;;
        prefer-*)
          [ -e "$TERMINAL_STATE_DIR/$a" ] || continue
          cand=$(terminal_variant_resolve "$a") || continue
          terminal_variant__usable "$cand" || continue
          saved+=("$cand:$(terminal_variant_field "$cand" rank)")
          ;;
      esac
    done
  done

  if [ ${#oneshot[@]} -gt 0 ]; then
    pool=("${oneshot[@]}")
  elif [ ${#saved[@]} -gt 0 ]; then
    pool=("${saved[@]}")
  else
    return 0
  fi
  local best="" best_rank="" entry erank
  for entry in "${pool[@]}"; do
    erank="${entry##*:}"
    if [ -z "$best" ] || [ "$erank" -lt "$best_rank" ]; then
      best="${entry%:*}"
      best_rank="$erank"
    fi
  done
  printf '%s\n' "$best"
}

# Upstream has no dcli template (the caller reads the UPSTREAM_* tables), and a
# starship source inherits its variant's prompt-from, so both exit early here.
# Paths are constructed, never existence-checked: the caller owns the fallback
# to main and then to UPSTREAM_* when a variant has no source for a shell/tool.
terminal_variant_source() {
  local id="$1" tool="$2" shell="$3" prompt_from="" row
  id=$(terminal_variant_resolve "$id") || return 1
  prompt_from=$(terminal_variant_field "$id" prompt-from) || return 1
  if [ "$tool" = starship ] && [ -n "$prompt_from" ]; then
    terminal_variant_source "$prompt_from" "$tool" "$shell"
    return
  fi
  case "$id" in upstream) return 1 ;; esac

  local oid osh source_rel="" render_as="" dir prefix name src
  for row in "${TERMINAL_VARIANT_OVERRIDES[@]}"; do
    IFS='|' read -r oid osh source_rel render_as <<<"$row"
    if [ "$oid" = "$id" ] && [ "$osh" = "$shell" ]; then
      break
    fi
    source_rel="" render_as=""
  done
  if [ -z "$source_rel" ]; then
    dir=$(terminal_variant_field "$id" dir) || return 1
    prefix=$(terminal_variant_field "$id" render-prefix) || return 1
    if [ "$id" = theme ]; then
      name=$(terminal_variant_theme_name --quiet) || return 1
      [ -n "$name" ] || return 1
      source_rel="_themes/$name"
      render_as="theme/$name"
    elif [ -n "$dir" ]; then
      source_rel="$dir/$shell"
      render_as="$prefix/$shell"
    else
      source_rel="$shell"
      render_as="$prefix/$shell"
    fi
  fi

  case "$tool" in
    starship) src="$TERMINAL_DOTFILES_DIR/$source_rel/starship.toml" ;;
    fastfetch) src="$TERMINAL_DOTFILES_DIR/$source_rel/fastfetch" ;;
    *) return 1 ;;
  esac
  printf '%s\t%s\n' "$src" "$render_as"
}

# --refresh follows a link into the render tree; its second component is the
# shell whose palette must re-render the template. A theme render names the theme
# there instead, so the caller keeps using the running shell for that case.
terminal_variant_render_shell() {
  local rel="${1#"$TERMINAL_RENDER_DIR"/}" rest
  [ "$rel" != "$1" ] || return 1
  rest="${rel#*/}"
  [ "$rest" != "$rel" ] || return 1
  printf '%s\n' "${rest%%/*}"
}

terminal_variant_default() {
  printf 'main\n'
}
