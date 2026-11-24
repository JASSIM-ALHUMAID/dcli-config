#!/bin/bash
# Per-shell prompt (starship) and system-info (fastfetch) configs. Sourced by
# apply-terminal-theme.sh, doctor.sh and tests/smoke.sh — one home for "which
# file does shell X wear", so the three never disagree.
#
# Resolution order, per shell and per tool:
#   0. dotfiles/terminal/_themes/<name>/{starship.toml,fastfetch/} — a THEME is
#      shell-independent and wins over every layer below. It is worn when
#      TERMINAL_THEME=<name> is set (apply-terminal-theme.sh --theme, one switch)
#      or state/terminal/theme names it (--use theme:<name>, standing). Any
#      one-shot --alt/--alt-v2/--alt-v3 beats a standing theme; a standing theme
#      that no longer exists is warned about once and skipped, so a deleted theme
#      can never break the prompt. A theme template may use {{live}}: the
#      directory state/terminal/live/<name>, where its generators keep art.
#   1. dotfiles/terminal/<shell>/{starship.toml,fastfetch/}  — ours, committed,
#      only for shells that ship no config of their own
#   2. the shell's own upstream copy, read in place from its checkout so
#      update-shells.sh keeps it current
# dotfiles/terminal/_alt/<shell>/ holds opt-in alternates for the upstream
# shells; TERMINAL_PREFER_ALT=1 (apply-terminal-theme.sh --alt, one switch) or
# the persistent state/terminal/prefer-alt flag (--use alt) puts them first.
# dotfiles/terminal/_alt-v2/<shell>/ is the second, hand-built alternate layer;
# it exists for every registry shell, and TERMINAL_PREFER_ALT_V2=1 (--alt-v2) or
# state/terminal/prefer-alt-v2 (--use alt-v2) puts it first, ahead of _alt. A
# one-shot --alt still beats a standing alt-v2 choice; with neither one-shot set,
# a saved alt-v2 flag beats a saved alt flag.
# dotfiles/terminal/_alt-v3/<shell>/fastfetch/ is the pixel-art edition of alt-v2:
# the same greeting with a half-block pixel logo (logo.txt) in place of the
# image. It holds fastfetch only; its prompt is alt-v2's. TERMINAL_PREFER_ALT_V3=1
# (--alt-v3) or state/terminal/prefer-alt-v3 (--use alt-v3) puts it first.
#
# Ours are TEMPLATES, never linked directly: most of these shells are Material
# You and recolour themselves from the wallpaper, so {{key}} (#rrggbb) and
# {{key.rgb}} (r;g;b, for fastfetch's 38;2;… codes) are filled from the shell's
# live palette (lib/palette.sh) into state/terminal/render/, which is linked.
# Each render records the palette it used (<rendered>.palette) for live art:
# a theme greeting whose fastfetch ships live-art draws its logo with Python,
# painted ahead of time by paint-terminal-art.sh into state/terminal/live/.
# Sourced after lib/wallpaper.sh and lib/palette.sh (only terminal_render needs
# them); callers own `set -euo pipefail`.

TERMINAL_LIB_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
TERMINAL_DOTFILES_DIR="${TERMINAL_DOTFILES_DIR:-$(readlink -f "$TERMINAL_LIB_DIR/../../dotfiles/terminal")}"

# Links the switcher owns. Fish reads both on every prompt / greeting. Read by
# the sourcing scripts, which shellcheck cannot see.
# shellcheck disable=SC2034
STARSHIP_LINK="$HOME/.config/starship.toml"
# shellcheck disable=SC2034
FASTFETCH_LINK="$HOME/.config/fastfetch"

# ── Upstream locations ───────────────────────────────────────────────────────
# end4pc has no starship of its own; it is a remix of end4, which does.
declare -A UPSTREAM_STARSHIP=(
  [caelestia]="$HOME/.local/share/caelestia/starship.toml"
  [cykler]="$HOME/.local/share/caelestia/starship.toml"
  [end4]="$HOME/.local/share/dots-hyprland/dots/.config/starship.toml"
  [end4pc]="$HOME/.local/share/dots-hyprland/dots/.config/starship.toml"
  [omarchy]="$HOME/.local/share/omarchy/config/starship.toml"
  [glyph]="$HOME/.local/share/glyph-rice/config/quickshell/glyph/term/starship.toml"
  [ryoku]="$HOME/.local/share/ryoku-shell/ryoku/apps/starship/starship.toml"
)
declare -A UPSTREAM_FASTFETCH=(
  [caelestia]="$HOME/.local/share/caelestia/fastfetch"
  [cykler]="$HOME/.local/share/caelestia/fastfetch"
  [omarchy]="$HOME/.local/share/omarchy/etc/fastfetch"
  [glyph]="$HOME/.local/share/glyph-rice/config/quickshell/glyph/term/fastfetch"
  [ryoku]="$HOME/.local/share/ryoku-shell/ryoku/apps/fastfetch"
)

# Files an upstream fastfetch config references but its checkout keeps elsewhere
# ("name=source" per entry). ryoku's installer drops the emblem into
# ~/.config/fastfetch itself; with the directory now shared that never happens,
# and kitty-direct renders nothing for a missing image.
declare -A UPSTREAM_FASTFETCH_EXTRAS=(
  [ryoku]="fastfetch-emblem.png=$HOME/.local/share/ryoku-shell/ryoku/assets/brand/fastfetch-emblem.png"
)

# Where composed and rendered configs live (gitignored with the rest of state/).
TERMINAL_STATE_DIR="${TERMINAL_STATE_DIR:-$(readlink -f "$TERMINAL_LIB_DIR/../../state")/terminal}"
TERMINAL_RENDER_DIR="$TERMINAL_STATE_DIR/render"
TERMINAL_PREFER_ALT_FLAG="$TERMINAL_STATE_DIR/prefer-alt"
TERMINAL_PREFER_ALT_V2_FLAG="$TERMINAL_STATE_DIR/prefer-alt-v2"
TERMINAL_PREFER_ALT_V3_FLAG="$TERMINAL_STATE_DIR/prefer-alt-v3"
TERMINAL_THEMES_DIR="$TERMINAL_DOTFILES_DIR/_themes"
TERMINAL_THEME_FILE="$TERMINAL_STATE_DIR/theme"
TERMINAL_LIVE_DIR="$TERMINAL_STATE_DIR/live"

# ── Themes ───────────────────────────────────────────────────────────────────
# terminal_theme_exists <name>: whether <name> is a usable theme — a directory
# under _themes/ with both templates (one missing either is not a theme yet).
# A name is never a path, so "../_alt-v2/xenon" is no theme.
terminal_theme_exists() {
  case "$1" in "" | .* | */*) return 1 ;; esac
  [ -f "$TERMINAL_THEMES_DIR/$1/starship.toml" ] && [ -f "$TERMINAL_THEMES_DIR/$1/fastfetch/config.jsonc" ]
}

# terminal_themes: the usable theme names, sorted, one per line.
terminal_themes() {
  local dir
  for dir in "$TERMINAL_THEMES_DIR"/*/; do
    dir=${dir%/}
    terminal_theme_exists "${dir##*/}" && echo "${dir##*/}"
  done | sort
}

# terminal_live_art <fastfetch dir>: the live-art directory that greeting shows
# — a theme opts in by shipping fastfetch/live-art holding {{live}}, rendered to
# state/terminal/live/<theme> — or return 1 when the greeting has no live art.
terminal_live_art() {
  local live=""
  [ -r "$1/live-art" ] || return 1
  IFS= read -r live <"$1/live-art" || true
  case "$live" in /*) echo "$live" ;; *) return 1 ;; esac
}

terminal_alt_oneshot() {
  [ "${TERMINAL_PREFER_ALT_V3:-0}" = 1 ] || [ "${TERMINAL_PREFER_ALT_V2:-0}" = 1 ] || [ "${TERMINAL_PREFER_ALT:-0}" = 1 ]
}

# terminal_theme_choice [--quiet]: prints the theme to wear, or nothing. The
# one-shot TERMINAL_THEME beats everything, a one-shot alt flag beats a saved
# theme. A name that is not a theme warns on stderr and is ignored; --quiet
# silences that for the resolver, which asks on every call (the apply script
# asks once, loudly, up front).
terminal_theme_choice() {
  local quiet=0 name="" origin
  [ "${1:-}" = --quiet ] && quiet=1
  if [ -n "${TERMINAL_THEME:-}" ]; then
    name=$TERMINAL_THEME origin="unknown theme '$TERMINAL_THEME'"
  elif terminal_alt_oneshot || [ ! -f "$TERMINAL_THEME_FILE" ]; then
    return 0
  else
    IFS= read -r name <"$TERMINAL_THEME_FILE" || true
    name=${name//[[:space:]]/}
    origin="saved theme '$name' no longer exists"
  fi
  [ -n "$name" ] || return 0
  if terminal_theme_exists "$name"; then
    echo "$name"
  elif [ "$quiet" = 0 ]; then
    echo "!! terminal: $origin — ignoring it" >&2
  fi
}

# A one-shot flag on this invocation beats a saved preference; between saved
# preferences the newest layer wins. That keeps `--alt` meaningful even while the
# standing choice is alt-v2.
terminal_alt_choice() {
  if [ "${TERMINAL_PREFER_ALT_V3:-0}" = 1 ]; then
    echo alt-v3
  elif [ "${TERMINAL_PREFER_ALT_V2:-0}" = 1 ]; then
    echo alt-v2
  elif [ "${TERMINAL_PREFER_ALT:-0}" = 1 ]; then
    echo alt
  elif [ -e "$TERMINAL_PREFER_ALT_V3_FLAG" ]; then
    echo alt-v3
  elif [ -e "$TERMINAL_PREFER_ALT_V2_FLAG" ]; then
    echo alt-v2
  elif [ -e "$TERMINAL_PREFER_ALT_FLAG" ]; then
    echo alt
  fi
}

terminal_prefers_alt() { [ "$(terminal_alt_choice)" = alt ]; }
terminal_prefers_alt_v2() { [ "$(terminal_alt_choice)" = alt-v2 ]; }
terminal_prefers_alt_v3() { [ "$(terminal_alt_choice)" = alt-v3 ]; }

# ── Resolver ─────────────────────────────────────────────────────────────────
# terminal_source <starship|fastfetch> <shell>: prints the path to link and
# returns 0, or returns 1 when no candidate exists (checkout not installed yet).
terminal_source() {
  local tool="$1" shell="$2" theme ours upstream alt="$TERMINAL_DOTFILES_DIR/_alt/$2" alt2="$TERMINAL_DOTFILES_DIR/_alt-v2/$2" alt3="$TERMINAL_DOTFILES_DIR/_alt-v3/$2"
  theme=$(terminal_theme_choice --quiet)
  if [ -n "$theme" ]; then
    if [ "$tool" = starship ]; then echo "$TERMINAL_THEMES_DIR/$theme/starship.toml"; else echo "$TERMINAL_THEMES_DIR/$theme/fastfetch"; fi
    return 0
  fi
  # alt-v3 owns the greeting only; its prompt is alt-v2's.
  if terminal_prefers_alt_v3; then
    [ "$tool" = fastfetch ] && [ -f "$alt3/fastfetch/config.jsonc" ] && { echo "$alt3/fastfetch"; return 0; }
  fi
  if terminal_prefers_alt_v2 || terminal_prefers_alt_v3; then
    [ "$tool" = starship ] && [ -f "$alt2/starship.toml" ] && { echo "$alt2/starship.toml"; return 0; }
    [ "$tool" = fastfetch ] && [ -f "$alt2/fastfetch/config.jsonc" ] && { echo "$alt2/fastfetch"; return 0; }
  fi
  if terminal_prefers_alt; then
    [ "$tool" = starship ] && [ -f "$alt/starship.toml" ] && { echo "$alt/starship.toml"; return 0; }
    [ "$tool" = fastfetch ] && [ -f "$alt/fastfetch/config.jsonc" ] && { echo "$alt/fastfetch"; return 0; }
  fi
  if [ "$tool" = starship ]; then
    ours="$TERMINAL_DOTFILES_DIR/$shell/starship.toml"
    upstream="${UPSTREAM_STARSHIP[$shell]:-}"
    [ -f "$ours" ] && { echo "$ours"; return 0; }
    [ -n "$upstream" ] && [ -f "$upstream" ] && { echo "$upstream"; return 0; }
  else
    ours="$TERMINAL_DOTFILES_DIR/$shell/fastfetch"
    upstream="${UPSTREAM_FASTFETCH[$shell]:-}"
    [ -f "$ours/config.jsonc" ] && { echo "$ours"; return 0; }
    if [ -n "$upstream" ] && [ -f "$upstream/config.jsonc" ]; then
      # Extras need a composed directory; terminal_compose_fastfetch fills it.
      if [ -n "${UPSTREAM_FASTFETCH_EXTRAS[$shell]:-}" ]; then
        echo "$TERMINAL_STATE_DIR/fastfetch/$shell"
      else
        echo "$upstream"
      fi
      return 0
    fi
  fi
  return 1
}

# ── Composition ──────────────────────────────────────────────────────────────
# terminal_compose_fastfetch <shell>: for a shell with extras, rebuild its
# directory as symlinks to every upstream file plus the extras, so the checkout
# is never written to by us. Rebuilt on each call, so files added upstream by an
# update appear. No-op for shells without extras. Returns 1 on a missing extra.
terminal_compose_fastfetch() {
  local shell="$1" upstream="${UPSTREAM_FASTFETCH[$1]:-}" dir entry name src f
  [ -n "${UPSTREAM_FASTFETCH_EXTRAS[$shell]:-}" ] || return 0
  dir="$TERMINAL_STATE_DIR/fastfetch/$shell"
  rm -rf "$dir" && mkdir -p "$dir" || return 1
  for f in "$upstream"/*; do
    [ -e "$f" ] && ln -s "$f" "$dir/${f##*/}"
  done
  for entry in ${UPSTREAM_FASTFETCH_EXTRAS[$shell]}; do
    name="${entry%%=*}"
    src="${entry#*=}"
    if [ ! -e "$src" ]; then
      echo "!! fastfetch extra for $shell missing: $src" >&2
      return 1
    fi
    ln -sf "$src" "$dir/$name"
  done
}

# ── Templates ────────────────────────────────────────────────────────────────
# A source under dotfiles/terminal/ is a template; its rendered twin keeps the
# variant (main | alt | alt-v2 | alt-v3 | theme) in the path, so --refresh can tell which one is worn.
terminal_is_template() { case "$1" in "$TERMINAL_DOTFILES_DIR"/*) return 0 ;; *) return 1 ;; esac; }

terminal_rendered_path() { # <template path> -> its rendered twin
  local rel="${1#"$TERMINAL_DOTFILES_DIR"/}" variant=main
  case "$rel" in
    _themes/*) variant=theme; rel="${rel#_themes/}" ;;
    _alt-v3/*) variant="alt-v3"; rel="${rel#_alt-v3/}" ;;
    _alt-v2/*) variant="alt-v2"; rel="${rel#_alt-v2/}" ;;
    _alt/*) variant=alt; rel="${rel#_alt/}" ;;
  esac
  echo "$TERMINAL_RENDER_DIR/$variant/$rel"
}

# terminal_target <tool> <shell>: what the link should point at.
terminal_target() {
  local src
  src=$(terminal_source "$1" "$2") || return 1
  if terminal_is_template "$src"; then terminal_rendered_path "$src"; else echo "$src"; fi
}

# terminal_keep_palette <rendered path> <palette json>: record the palette a
# render used as <rendered path>.palette, beside its .sig. Live art paints with
# it (paint-terminal-art.sh): the picture matches the greeting it sits in, and
# palette_for — seconds when it has to run matugen — stays off the greeting's
# path. Rewritten only when it differs; atomic, so a painter never reads half.
terminal_keep_palette() {
  local file="$1.palette" kept=""
  [ -r "$file" ] && { IFS= read -r kept <"$file" || true; }
  [ "$kept" = "$2" ] && return 0
  printf '%s\n' "$2" >"$file.$BASHPID.tmp" && mv -f "$file.$BASHPID.tmp" "$file" && return 0
  rm -f "$file.$BASHPID.tmp"
  return 1
}

# terminal_render_palette <rendered path>: the palette JSON its last render
# used, or return 1 when none is on record.
terminal_render_palette() {
  local palette=""
  [ -r "$1.palette" ] || return 1
  IFS= read -r palette <"$1.palette" || true
  [ -n "$palette" ] || return 1
  echo "$palette"
}

# terminal_render <shell> <template path>: fill the template (file or fastfetch
# directory) from the shell's palette (and, for a theme, its {{live}} dir) into its rendered twin. Skipped when the
# palette and template are unchanged since the last render (a cheap signature),
# so --refresh can run on every terminal start. Atomic: a reader never sees a
# half-written config, and an unfilled {{token}} fails the render instead of
# shipping it. Either way the palette it wears is on record (terminal_keep_palette).
terminal_render() {
  local shell="$1" src="$2" out palette sig tmp k v hex f live="" live_escaped
  local -a sed_args=()
  # One template serves caelestia and cykler; the rendered text names its shell.
  sed_args+=(-e "s/{{shell}}/$shell/g")
  out=$(terminal_rendered_path "$src")
  palette=$(palette_for "$shell" "$(shell_wallpaper "$shell")")
  case "$src" in
    "$TERMINAL_THEMES_DIR"/*)
      live="${src#"$TERMINAL_THEMES_DIR"/}"
      live="$TERMINAL_LIVE_DIR/${live%%/*}"
      ;;
  esac
  # The shell is part of the signature too: the shared dashboard renders a
  # different signature line for caelestia than for cykler.
  sig=$( { echo "$palette"; echo "shell=$shell"; [ -z "$live" ] || echo "live=$live"; find "$src" -type f -exec cat {} +; } | sha256sum | cut -c1-32)
  if [ -e "$out" ] && [ "$(cat "$out.sig" 2>/dev/null)" = "$sig" ]; then
    terminal_keep_palette "$out" "$palette"
    return
  fi
  while IFS='=' read -r k v; do
    hex=${v#\#}
    sed_args+=(-e "s/{{$k}}/$v/g" -e "s/{{$k.rgb}}/$((16#${hex:0:2}));$((16#${hex:2:2}));$((16#${hex:4:2}))/g")
  done < <(jq -r 'to_entries[] | "\(.key)=\(.value)"' <<<"$palette")
  if [ -n "$live" ]; then
    live_escaped=$(printf '%s' "$live" | sed 's/[&|\\]/\\&/g') || return 1
    sed_args+=(-e "s|{{live}}|$live_escaped|g")
  fi
  mkdir -p "$(dirname "$out")" || return 1
  tmp="$out.tmp"
  rm -rf "$tmp"
  if [ -d "$src" ]; then
    cp -r "$src" "$tmp" || return 1
    # logo.png rides along untouched; only text is templated.
    for f in "$tmp"/*; do [ -f "$f" ] && grep -qI . "$f" && sed -i "${sed_args[@]}" "$f"; done
  else
    sed "${sed_args[@]}" "$src" >"$tmp" || return 1
  fi
  if grep -rIqE '\{\{[a-zA-Z.]+\}\}' "$tmp"; then
    echo "!! $shell: unknown palette token in ${src#"$TERMINAL_DOTFILES_DIR"/}: $(grep -rIhoE '\{\{[a-zA-Z.]+\}\}' "$tmp" | sort -u | tr '\n' ' ')" >&2
    rm -rf "$tmp"
    return 1
  fi
  rm -rf "$out" && mv -T "$tmp" "$out" || return 1
  terminal_keep_palette "$out" "$palette" || return 1
  echo "$sig" >"$out.sig"
}
