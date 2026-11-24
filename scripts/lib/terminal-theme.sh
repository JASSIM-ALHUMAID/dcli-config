#!/bin/bash
# Per-shell prompt (starship) and system-info (fastfetch) configs. Sourced by
# apply-terminal-theme.sh, doctor.sh and tests/smoke.sh — one home for "which
# file does shell X wear", so the three never disagree.
#
# Which variant is worn, its precedence, its source path and its rendered path
# all come from lib/terminal-variants.sh: this file only turns that decision
# into the concrete file to link, falling back from a missing variant template
# to main and then to the shell's own checkout (upstream has no template).
# Themes are shell-independent: dotfiles/terminal/_themes/<name>/ with both
# templates wins over the variant layers, while a one-shot --pixel/--alt beats
# a standing theme. A vanished saved theme is warned about once and skipped, so
# a deleted theme can never break the prompt. A theme template may use {{live}}:
# the directory state/terminal/live/<name>, where its generators keep art.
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

# The table owns variant ids, state files, precedence and source paths.
# shellcheck source=lib/terminal-variants.sh disable=SC1091
. "$TERMINAL_LIB_DIR/terminal-variants.sh" || return 1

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
# The applier still writes these paths by name; the table owns them from Task 4.
# shellcheck disable=SC2034
TERMINAL_PREFER_ALT_FLAG="$TERMINAL_STATE_DIR/prefer-alt"
# shellcheck disable=SC2034
TERMINAL_PREFER_ALT_V2_FLAG="$TERMINAL_STATE_DIR/prefer-alt-v2"
# shellcheck disable=SC2034
TERMINAL_PREFER_ALT_V3_FLAG="$TERMINAL_STATE_DIR/prefer-alt-v3"
TERMINAL_THEMES_DIR="$TERMINAL_DOTFILES_DIR/_themes"
# shellcheck disable=SC2034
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

# terminal_theme_choice [--quiet]: the one-time warning hook for the applier.
# The table validates the name and owns the one-shot/saved channel rule.
terminal_theme_choice() {
  terminal_variant_theme_name "$@"
}

# ── Resolver ─────────────────────────────────────────────────────────────────
# terminal_source__exists <tool> <path>: the table constructs paths but never
# checks them, so the concrete file a tool reads must be tested before use.
terminal_source__exists() {
  case "$1" in
    starship) [ -f "$2" ] ;;
    fastfetch) [ -f "$2/config.jsonc" ] ;;
    *) return 1 ;;
  esac
}

# terminal_source__variant <id> <tool> <shell>: a registry source, only when its
# template is actually installed for this shell and tool.
terminal_source__variant() {
  local pair src
  pair=$(terminal_variant_source "$1" "$2" "$3") || return 1
  src=${pair%%$'\t'*}
  terminal_source__exists "$2" "$src" || return 1
  echo "$src"
}

# terminal_source__upstream <tool> <shell>: the shell's own checkout, read in
# place so update-shells.sh keeps it current. Upstream has no dcli template.
terminal_source__upstream() {
  local tool="$1" shell="$2" upstream
  if [ "$tool" = starship ]; then
    upstream=${UPSTREAM_STARSHIP[$shell]:-}
    [ -n "$upstream" ] && [ -f "$upstream" ] || return 1
    echo "$upstream"
  else
    upstream=${UPSTREAM_FASTFETCH[$shell]:-}
    [ -n "$upstream" ] && [ -f "$upstream/config.jsonc" ] || return 1
    if [ -n "${UPSTREAM_FASTFETCH_EXTRAS[$shell]:-}" ]; then
      # Extras need a composed directory; terminal_compose_fastfetch fills it.
      echo "$TERMINAL_STATE_DIR/fastfetch/$shell"
    else
      echo "$upstream"
    fi
  fi
}

# terminal_source <starship|fastfetch> <shell>: prints the path to link and
# returns 0, or returns 1 when no candidate exists (checkout not installed yet).
terminal_source() {
  local tool="$1" shell="$2" id default
  id=$(terminal_variant_selected) || return 1
  default=$(terminal_variant_default) || return 1
  [ -n "$id" ] || id=$default
  if [ "$id" != upstream ]; then
    if terminal_source__variant "$id" "$tool" "$shell"; then return 0; fi
    if [ "$id" != "$default" ] && terminal_source__variant "$default" "$tool" "$shell"; then return 0; fi
  fi
  terminal_source__upstream "$tool" "$shell"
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
# variant's render identity in the path, so --refresh can tell which one is worn.
terminal_is_template() { case "$1" in "$TERMINAL_DOTFILES_DIR"/*) return 0 ;; *) return 1 ;; esac; }

# terminal_rendered_path <template path> [shell]: its rendered twin. The table
# owns the render identity, so a source living in _alt that renders as main
# (caelestia and cykler share one dashboard template) lands under
# main/<shell>/, not alt/<shell>/. Callers that know the shell pass it in: the
# shared source path alone cannot say which shell's palette it wears.
terminal_rendered_path() {
  local src="$1" hint="${2:-}" rel="${1#"$TERMINAL_DOTFILES_DIR"/}" tool dir="" shell name tail pair source render_as=""
  local id cand vdir prefix suffix="" lookup_shell
  [ "$rel" != "$1" ] || return 1
  case "$1" in */starship.toml) tool=starship ;; *) tool=fastfetch ;; esac

  # A theme render is named for the theme, not the shell that happens to wear it.
  case "$rel" in
    _themes/*)
      name="${rel#_themes/}"; name="${name%%/*}"
      tail="${rel#_themes/"$name"}"; tail="${tail#/}"
      [ -z "$tail" ] || suffix="/$tail"
      echo "$TERMINAL_RENDER_DIR/theme/$name$suffix"
      return 0
      ;;
  esac

  case "$rel" in
    _*) dir="${rel%%/*}"; shell="${rel#*/}"; shell="${shell%%/*}" ;;
    *) shell="${rel%%/*}" ;;
  esac
  if [ -n "$dir" ]; then
    tail="${rel#"$dir/$shell"}"
  else
    tail="${rel#"$shell"}"
  fi
  tail="${tail#/}"

  # Ask the table which id constructs this exact source; that also discovers
  # per-shell overrides without a second copy of the override list here.
  lookup_shell=$shell
  [ -z "$hint" ] || lookup_shell=$hint
  for id in $(terminal_variant_list); do
    pair=$(terminal_variant_source "$id" "$tool" "$lookup_shell" 2>/dev/null) || continue
    source=${pair%%$'\t'*}
    case "$src" in
      "$source" | "$source"/*) ;;
      *) continue ;;
    esac
    render_as=${pair#*$'\t'}
    break
  done
  if [ -z "$render_as" ]; then
    # A starship template may inherit another variant's source (pixel's prompt
    # is main's); in that case the directory's own render prefix still wins.
    if [ -z "$dir" ]; then
      id=$(terminal_variant_default)
    else
      id=""
      for cand in $(terminal_variant_list); do
        vdir=$(terminal_variant_field "$cand" dir) || continue
        if [ "$vdir" = "$dir" ]; then id=$cand; break; fi
      done
      [ -n "$id" ] || id=$(terminal_variant_default)
    fi
    prefix=$(terminal_variant_field "$id" render-prefix) || return 1
    render_as="$prefix/$shell"
  fi
  [ -z "$tail" ] || suffix="/$tail"
  echo "$TERMINAL_RENDER_DIR/$render_as$suffix"
}

# terminal_target <tool> <shell>: what the link should point at.
terminal_target() {
  local src
  src=$(terminal_source "$1" "$2") || return 1
  if terminal_is_template "$src"; then terminal_rendered_path "$src" "$2"; else echo "$src"; fi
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

# terminal_render <shell> <template path> [rendered path]: fill the template
# (file or fastfetch directory) from the shell's palette (and, for a theme, its
# {{live}} dir) into its rendered twin. The optional third argument is where a
# --refresh must write to refresh a worn link in place (e.g. a legacy prefix);
# otherwise the template's current render identity is used. Skipped when the
# palette, the shell name (one dashboard serves caelestia and cykler) and the
# template are unchanged since the last render (a cheap signature),
# so --refresh can run on every terminal start. Atomic: a reader never sees a
# half-written config, and an unfilled {{token}} fails the render instead of
# shipping it. Either way the palette it wears is on record (terminal_keep_palette).
terminal_render() {
  local shell="$1" src="$2" out="${3:-}" palette sig tmp k v hex f live="" live_escaped
  local -a sed_args=()
  # One template serves caelestia and cykler; the rendered text names its shell.
  sed_args+=(-e "s/{{shell}}/$shell/g")
  [ -n "$out" ] || out=$(terminal_rendered_path "$src" "$shell")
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
