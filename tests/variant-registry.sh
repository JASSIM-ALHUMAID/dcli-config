#!/bin/bash
# Focused gate for scripts/lib/terminal-variants.sh: the declarative table and
# its small interface, plus the resolver in lib/terminal-theme.sh that consumes
# it. Self-contained fixture state so it never touches state/.
# Callers own `set -euo pipefail`; this gate uses the smoke suite's `set -u` style.

set -u

REPO_DIR=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)
MODULE="$REPO_DIR/scripts/lib/terminal-variants.sh"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; failures=$((failures + 1)); }

assert_eq() { # <label> <expected> <actual>
  if [ "$2" = "$3" ]; then
    ok "$1"
  else
    bad "$1 (expected '$2', got '$3')"
  fi
}

# ── Fixture ────────────────────────────────────────────────────────────────────
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export TERMINAL_STATE_DIR="$fixture/state"
export TERMINAL_DOTFILES_DIR="$fixture/dotfiles"
mkdir -p "$TERMINAL_STATE_DIR" "$TERMINAL_DOTFILES_DIR/_themes/transit/fastfetch"
: >"$TERMINAL_DOTFILES_DIR/_themes/transit/starship.toml"
: >"$TERMINAL_DOTFILES_DIR/_themes/transit/fastfetch/config.jsonc"
# A caller's exported preference must not bleed into these fixtures.
unset TERMINAL_THEME TERMINAL_PREFER_UPSTREAM TERMINAL_PREFER_PIXEL TERMINAL_PREFER_ALT TERMINAL_PREFER_LEGACY
unset TERMINAL_PREFER_ALT_V2 TERMINAL_PREFER_ALT_V3

# The path is resolved at runtime, so shellcheck cannot follow the source.
# shellcheck disable=SC1090,SC1091
if ! . "$MODULE"; then
  bad "cannot source $MODULE"
  printf 'variant-registry: %s failure(s)\n' "$failures"
  exit 1
fi

# ── Assertions ─────────────────────────────────────────────────────────────────
assert_eq "registry: canonical ids in precedence order" \
  "upstream theme pixel main alt legacy" "$(terminal_variant_list)"
assert_eq "registry: default is main" "main" "$(terminal_variant_default)"

resolve_ok() { # <token> <expected>
  local got
  if got=$(terminal_variant_resolve "$1"); then
    assert_eq "registry: resolve '$1'" "$2" "$got"
  else
    bad "registry: resolve '$1' (expected '$2', exited 1)"
  fi
}
resolve_ok alt-v2 main
resolve_ok --alt-v2 main
resolve_ok prefer-alt-v2 main
resolve_ok TERMINAL_PREFER_ALT_V2 main
resolve_ok alt-v3 pixel
resolve_ok --alt-v3 pixel
resolve_ok prefer-alt-v3 pixel
resolve_ok TERMINAL_PREFER_ALT_V3 pixel
resolve_ok theme:transit theme
if terminal_variant_resolve not-a-variant >/dev/null 2>&1; then
  bad "registry: unknown token was accepted"
else
  ok "registry: unknown token exits 1"
fi

assert_eq "registry: pixel prompt-from is main" "main" "$(terminal_variant_field pixel prompt-from)"
assert_eq "registry: main render-prefix is main" "main" "$(terminal_variant_field main render-prefix)"
assert_eq "registry: upstream rank is 0" "0" "$(terminal_variant_field upstream rank)"
assert_eq "registry: legacy state file is prefer-legacy" "prefer-legacy" "$(terminal_variant_field legacy state)"

# Every id × field must answer under `set -u`, including the trailing-empty
# aliases/dir fields that `read -a` would otherwise leave unbound.
field_gaps=""
for id in $(terminal_variant_list); do
  for field in dir flag env state rank prompt-from render-prefix aliases; do
    terminal_variant_field "$id" "$field" >/dev/null 2>&1 || field_gaps+=" $id/$field"
  done
done
if [ -z "$field_gaps" ]; then
  ok "registry: all 48 id/field queries succeed under set -u"
else
  bad "registry: unbound fields:$field_gaps"
fi
assert_eq "registry: upstream aliases is empty" "" "$(terminal_variant_field upstream aliases)"
assert_eq "registry: legacy aliases is empty" "" "$(terminal_variant_field legacy aliases)"
assert_eq "registry: main dir is empty (bare shell dir)" "" "$(terminal_variant_field main dir)"

# One-shot channel wins over any saved state, whatever the ranks.
: >"$TERMINAL_STATE_DIR/prefer-alt"
assert_eq "registry: one-shot pixel beats saved alt" "pixel" "$(TERMINAL_PREFER_PIXEL=1 terminal_variant_selected)"
# Within the saved channel the lower rank wins.
rm -f "$TERMINAL_STATE_DIR"/prefer-*
: >"$TERMINAL_STATE_DIR/prefer-pixel"
: >"$TERMINAL_STATE_DIR/prefer-alt"
assert_eq "registry: saved pixel outranks saved alt" "pixel" "$(terminal_variant_selected)"
# A one-shot alt beats a standing pixel choice.
rm -f "$TERMINAL_STATE_DIR"/prefer-*
: >"$TERMINAL_STATE_DIR/prefer-pixel"
assert_eq "registry: one-shot alt beats saved pixel" "alt" "$(TERMINAL_PREFER_ALT=1 terminal_variant_selected)"
# A saved alias from the table works like its canonical state file.
rm -f "$TERMINAL_STATE_DIR"/prefer-*
: >"$TERMINAL_STATE_DIR/prefer-alt-v3"
assert_eq "registry: saved prefer-alt-v3 alias selects pixel" "pixel" "$(terminal_variant_selected)"

# A saved theme whose templates have vanished is ignored in every channel.
rm -f "$TERMINAL_STATE_DIR"/prefer-*
printf 'vanished\n' >"$TERMINAL_STATE_DIR/theme"
assert_eq "registry: vanished saved theme name is empty" "" "$(terminal_variant_theme_name --quiet)"
assert_eq "registry: vanished saved theme does not select theme" "" "$(terminal_variant_selected)"
if terminal_variant_source theme starship xenon >/dev/null 2>&1; then
  bad "registry: vanished saved theme still produced a source"
else
  ok "registry: vanished saved theme has no source"
fi
rm -f "$TERMINAL_STATE_DIR/theme"

assert_eq "registry: theme name from env" "transit" "$(TERMINAL_THEME=transit terminal_variant_theme_name)"
assert_eq "registry: bogus theme name is empty" "" "$(TERMINAL_THEME=bogus terminal_variant_theme_name --quiet)"

# A source is a source path plus a render identity, as two tab-separated fields.
src=$(terminal_variant_source main starship xenon)
tabs=$(printf '%s' "$src" | tr -cd '\t' | wc -c | tr -d '[:space:]')
assert_eq "registry: source prints two tab-separated fields" "1" "$tabs"
assert_eq "registry: main starship render identity" "main/xenon" "$(printf '%s' "$src" | cut -f2)"
case "$(printf '%s' "$src" | cut -f1)" in
  */xenon/starship.toml) ok "registry: main starship source is the bare shell dir" ;;
  *) bad "registry: main starship source path: $src" ;;
esac
src=$(terminal_variant_source main starship caelestia)
assert_eq "registry: caelestia main render identity" "main/caelestia" "$(printf '%s' "$src" | cut -f2)"
case "$(printf '%s' "$src" | cut -f1)" in
  */_alt/caelestia/starship.toml) ok "registry: caelestia main reads the alt dashboard" ;;
  *) bad "registry: caelestia main source path: $src" ;;
esac
src=$(terminal_variant_source main starship cykler)
assert_eq "registry: cykler main render identity" "main/cykler" "$(printf '%s' "$src" | cut -f2)"
assert_eq "registry: render path maps back to its shell" "xenon" \
  "$(terminal_variant_render_shell "$TERMINAL_STATE_DIR/render/main/xenon/starship.toml")"

# ── On-disk layout (Task 2) ────────────────────────────────────────────────────
# The registry module constructs paths but never checks them; the real tree is
# the other half of the contract, so assert it against the checkout, not the
# throwaway TERMINAL_DOTFILES_DIR fixture above.
REGISTRY_SHELLS=(ambxst caelestia cykler dms end4 end4pc glyph noctalia omarchy ryoku xenon)
LEGACY_SHELLS=(ambxst dms end4 end4pc noctalia xenon)
terminal_root="$REPO_DIR/dotfiles/terminal"
layout_gaps=""
for shell in "${REGISTRY_SHELLS[@]}"; do
  for rel in "$shell/fastfetch/config.jsonc" "$shell/starship.toml" \
             "_pixel/$shell/fastfetch/config.jsonc"; do
    [ -f "$terminal_root/$rel" ] || layout_gaps+=" $rel"
  done
done
for shell in "${LEGACY_SHELLS[@]}"; do
  rel="_legacy/$shell/fastfetch/config.jsonc"
  [ -f "$terminal_root/$rel" ] || layout_gaps+=" $rel"
done
# Four of the six legacy shells keep a committed prompt; end4/end4pc defer upstream.
LEGACY_PROMPT_SHELLS=(ambxst dms noctalia xenon)
for shell in "${LEGACY_PROMPT_SHELLS[@]}"; do
  rel="_legacy/$shell/starship.toml"
  [ -f "$terminal_root/$rel" ] || layout_gaps+=" $rel"
done
if [ -z "$layout_gaps" ]; then
  ok "layout: every shell has a main greeting, prompt and pixel greeting; legacy kept for 6 (4 with prompts)"
else
  bad "layout: missing files:$layout_gaps"
fi

if grep -qF '{{shell}}' "$terminal_root/_alt/caelestia/fastfetch/config.jsonc"; then
  ok "layout: the caelestia dashboard template carries the {{shell}} token"
else
  bad "layout: the caelestia dashboard template lacks {{shell}}"
fi

# One template must render two distinct signature lines: the shell name is part
# of the output, not just of the render path. Render both into the fixture.
render_sig_dir="$fixture/render-sigs"
mkdir -p "$render_sig_dir"
for shell in caelestia cykler; do
  if ! HOME="$fixture/home" TERMINAL_DOTFILES_DIR="$terminal_root" TERMINAL_STATE_DIR="$render_sig_dir" bash -c '
    . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh" || exit 1
    . "'"$REPO_DIR"'/scripts/lib/palette.sh" || exit 1
    . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh" || exit 1
    terminal_render "'"$shell"'" "$TERMINAL_DOTFILES_DIR/_alt/'"$shell"'/fastfetch"
  ' >/dev/null 2>&1; then
    bad "layout: could not render the shared dashboard for $shell"
  fi
done
sig_cael=$(grep -F '󰙴' "$render_sig_dir/render/main/caelestia/fastfetch/config.jsonc" 2>/dev/null || true)
sig_cyk=$(grep -F '󰙴' "$render_sig_dir/render/main/cykler/fastfetch/config.jsonc" 2>/dev/null || true)
if [ -n "$sig_cael" ] && [ -n "$sig_cyk" ] && [ "$sig_cael" != "$sig_cyk" ] &&
    grep -qF 'caelestia ·' <<<"$sig_cael" && grep -qF 'cykler ·' <<<"$sig_cyk"; then
  ok "layout: {{shell}} renders distinct caelestia/cykler signature lines"
else
  bad "layout: {{shell}} signatures collided (caelestia='$sig_cael', cykler='$sig_cyk')"
fi

# The main greeting must wear the high-resolution kitty logo like every other
# main shell, not the alt dashboard's text logo; each shell keeps its own mark.
for shell in caelestia cykler; do
  rendered="$render_sig_dir/render/main/$shell/fastfetch"
  if grep -qF '"type": "kitty"' "$rendered/config.jsonc" 2>/dev/null &&
      grep -qF '"preserveAspectRatio": true' "$rendered/config.jsonc" 2>/dev/null &&
      [ -f "$rendered/logo.png" ] && [ -f "$terminal_root/$shell/fastfetch/logo.png" ]; then
    ok "layout: $shell main uses its own high-resolution kitty logo"
  else
    bad "layout: $shell main lacks the high-resolution kitty logo"
  fi
done

for shell in caelestia cykler; do
  src=$(terminal_variant_source main fastfetch "$shell")
  case "$(printf '%s' "$src" | cut -f1)" in
    */_alt/$shell/fastfetch) ok "registry: main fastfetch for $shell reads its alt dashboard" ;;
    *) bad "registry: main fastfetch source for $shell: $src" ;;
  esac
  assert_eq "registry: main fastfetch render identity for $shell" "main/$shell" \
    "$(printf '%s' "$src" | cut -f2)"
done

# ── Resolver (Task 3) ──────────────────────────────────────────────────────────
# terminal-theme.sh is the caller-facing resolver; every variant decision must
# come from the registry. The fake dotfiles above only exercises the table, so
# these assertions use the real read-only tree with a separate throwaway state
# directory.
export TERMINAL_DOTFILES_DIR="$terminal_root"
export TERMINAL_STATE_DIR="$fixture/resolver-state"
mkdir -p "$TERMINAL_STATE_DIR"
unset TERMINAL_THEME TERMINAL_PREFER_UPSTREAM TERMINAL_PREFER_PIXEL TERMINAL_PREFER_ALT TERMINAL_PREFER_LEGACY
unset TERMINAL_PREFER_ALT_V2 TERMINAL_PREFER_ALT_V3
# shellcheck disable=SC1090,SC1091
. "$REPO_DIR/scripts/lib/terminal-theme.sh" || {
  bad "cannot source terminal-theme.sh"
  printf 'variant-registry: %s failure(s)\n' "$failures"
  exit 1
}

resolver_state="$TERMINAL_STATE_DIR"
resolver_root="$TERMINAL_DOTFILES_DIR"
resolver_render="$TERMINAL_RENDER_DIR"
clean_state() { rm -f "$resolver_state"/prefer-* "$resolver_state/theme"; }

clean_state
assert_eq "resolver: default starship is main" \
  "$resolver_root/xenon/starship.toml" "$(terminal_source starship xenon)"
assert_eq "resolver: the alt-v2 alias stays on main" \
  "$resolver_root/xenon/starship.toml" "$(TERMINAL_PREFER_ALT_V2=1 terminal_source starship xenon)"
assert_eq "resolver: the pixel greeting is the pixel template" \
  "$resolver_root/_pixel/xenon/fastfetch" "$(TERMINAL_PREFER_ALT_V3=1 terminal_source fastfetch xenon)"
assert_eq "resolver: the pixel prompt inherits main" \
  "$resolver_root/xenon/starship.toml" "$(TERMINAL_PREFER_ALT_V3=1 terminal_source starship xenon)"
assert_eq "resolver: the legacy greeting is the legacy template" \
  "$resolver_root/_legacy/xenon/fastfetch" "$(TERMINAL_PREFER_LEGACY=1 terminal_source fastfetch xenon)"
for shell in caelestia cykler; do
  assert_eq "resolver: $shell fastfetch reads the dashboard source" \
    "$resolver_root/_alt/$shell/fastfetch" "$(terminal_source fastfetch "$shell")"
  assert_eq "resolver: $shell dashboard renders under main" \
    "$resolver_render/main/$shell/fastfetch" \
    "$(terminal_rendered_path "$resolver_root/_alt/$shell/fastfetch" "$shell")"
  assert_eq "resolver: $shell dashboard file renders under main" \
    "$resolver_render/main/$shell/fastfetch/config.jsonc" \
    "$(terminal_rendered_path "$resolver_root/_alt/$shell/fastfetch/config.jsonc" "$shell")"
done
assert_eq "resolver: legacy renders under legacy" \
  "$resolver_render/legacy/xenon/fastfetch" \
  "$(terminal_rendered_path "$resolver_root/_legacy/xenon/fastfetch")"
assert_eq "resolver: pixel renders under pixel" \
  "$resolver_render/pixel/xenon/fastfetch" \
  "$(terminal_rendered_path "$resolver_root/_pixel/xenon/fastfetch")"
assert_eq "render: pixel render path maps back to its shell" "xenon" \
  "$(terminal_variant_render_shell "$resolver_render/pixel/xenon/starship.toml")"
assert_eq "render: old alt-v3 render path maps back to its shell" "xenon" \
  "$(terminal_variant_render_shell "$resolver_render/alt-v3/xenon/starship.toml")"
# paint-terminal-art.sh resolves a theme's rendered greeting with one argument.
assert_eq "resolver: one-arg theme rendered path" "$resolver_render/theme/transit/fastfetch" \
  "$(terminal_rendered_path "$resolver_root/_themes/transit/fastfetch")"

# Upstream has no dcli template: the resolver must bypass the table and read the
# UPSTREAM_* tables directly, both when forced and as the final fallback. A
# fixture HOME and dotfiles tree keep the tables under the test's control.
mkdir -p "$fixture/home/.local/share/caelestia/fastfetch" "$fixture/empty-dotfiles"
: >"$fixture/home/.local/share/caelestia/starship.toml"
: >"$fixture/home/.local/share/caelestia/fastfetch/config.jsonc"
upstream_check() { # <label> <expected> <body run in the fixture shell>
  local got
  got=$(HOME="$fixture/home" TERMINAL_STATE_DIR="$resolver_state" \
    TERMINAL_DOTFILES_DIR="$fixture/empty-dotfiles" bash -c '
      unset TERMINAL_THEME TERMINAL_PREFER_UPSTREAM TERMINAL_PREFER_PIXEL TERMINAL_PREFER_ALT TERMINAL_PREFER_LEGACY
      unset TERMINAL_PREFER_ALT_V2 TERMINAL_PREFER_ALT_V3
      . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh" || exit 1
      '"$3") || { bad "$1 (no source)"; return; }
  assert_eq "$1" "$2" "$got"
}
upstream_check "resolver: upstream one-shot bypasses the template tree" \
  "$fixture/home/.local/share/caelestia/starship.toml" \
  'TERMINAL_PREFER_UPSTREAM=1 terminal_source starship caelestia'
upstream_check "resolver: a missing template falls back to upstream" \
  "$fixture/home/.local/share/caelestia/fastfetch" \
  'terminal_source fastfetch caelestia'

# ── Scripts (Task 4) ──────────────────────────────────────────────────────────
# The two user-facing scripts must take their flags, state files and sources from
# the same table. A fixture HOME owns active.conf and the upstream checkout; a
# shell named "none" makes a --use re-exec stop after writing its state.
scripts_home="$fixture/scripts-home"
scripts_state="$fixture/scripts-state"
apply_script="$REPO_DIR/scripts/apply-terminal-theme.sh"
preview_script="$REPO_DIR/scripts/preview-terminal-themes.sh"
mkdir -p "$scripts_home/.config/hypr/shells" "$scripts_state" \
    "$scripts_home/.local/share/caelestia/fastfetch"
printf 'none\n' >"$scripts_home/.config/hypr/shells/active.conf"
: >"$scripts_home/.local/share/caelestia/starship.toml"
: >"$scripts_home/.local/share/caelestia/fastfetch/config.jsonc"

apply_out() { # <args...>: applier stdout (stderr carries its diagnostics)
    HOME="$scripts_home" TERMINAL_STATE_DIR="$scripts_state" \
    TERMINAL_DOTFILES_DIR="$terminal_root" bash "$apply_script" "$@" 2>/dev/null
}
apply_quiet() { apply_out "$@" >/dev/null || true; }
preview_out() {
    HOME="$scripts_home" TERMINAL_DOTFILES_DIR="$terminal_root" \
    bash "$preview_script" "$@" 2>/dev/null
}
reset_scripts_state() { rm -rf "$scripts_state"; mkdir -p "$scripts_state"; }
state_files() { # names of every saved state file, space-separated
    local f out=""
    for f in "$scripts_state"/*; do
        [ -e "$f" ] && out+="${out:+ }${f##*/}"
    done
    printf '%s\n' "$out"
}
variant_state_files() { # the same, without the theme name file
    local f out=""
    for f in "$scripts_state"/*; do
        [ -e "$f" ] || continue
        [ "${f##*/}" = theme ] && continue
        out+="${out:+ }${f##*/}"
    done
    printf '%s\n' "$out"
}
assert_shows() { # <label> <needle> <haystack>
    case "$3" in
        *"$2"*) ok "$1" ;;
        *) bad "$1 (missing '$2' in: $3)" ;;
    esac
}
seed_state() {
    local id alias state
    for id in $(terminal_variant_list); do
        state=$(terminal_variant_field "$id" state)
        [ -n "$state" ] && : >"$scripts_state/$state"
        for alias in $(terminal_variant_field "$id" aliases); do
            case "$alias" in prefer-*) : >"$scripts_state/$alias" ;; esac
        done
    done
    printf 'transit\n' >"$scripts_state/theme"
}

# One-shot flags, including the old tokens, go through the registry resolver.
reset_scripts_state
out=$(apply_out --dry-run --alt-v2 xenon)
assert_shows "applier: --alt-v2 renders under main" "render/main/xenon/starship.toml" "$out"
out=$(apply_out --dry-run --alt-v3 caelestia)
assert_shows "applier: --alt-v3 prompt inherits main" "render/main/caelestia/starship.toml" "$out"
assert_shows "applier: --alt-v3 greeting is pixel" "render/pixel/caelestia/fastfetch" "$out"
out=$(apply_out --dry-run --upstream caelestia)
assert_shows "applier: --upstream bypasses templates" \
    "$scripts_home/.local/share/caelestia/starship.toml" "$out"

# --use writes the table's state file for every canonical id; theme needs a name.
for id in $(terminal_variant_list); do
    [ "$id" = theme ] && continue
    reset_scripts_state
    apply_quiet --use "$id"
    state=$(terminal_variant_field "$id" state)
    if [ -n "$state" ]; then
        if [ -e "$scripts_state/$state" ]; then
            ok "applier: --use $id writes $state"
        else
            bad "applier: --use $id did not write $state"
        fi
    else
        assert_eq "applier: --use $id leaves no saved state" "" "$(state_files)"
    fi
done
reset_scripts_state
apply_quiet --use legacy
out=$(apply_out --dry-run xenon)
assert_shows "applier: saved legacy renders under legacy" "render/legacy/xenon/starship.toml" "$out"
reset_scripts_state
: >"$scripts_state/prefer-pixel"
apply_quiet --use upstream
if [ -e "$scripts_state/prefer-upstream" ] && [ ! -e "$scripts_state/prefer-pixel" ]; then
    ok "applier: --use upstream persists and supersedes pixel"
else
    bad "applier: --use upstream did not persist: $(state_files)"
fi
out=$(apply_out --dry-run caelestia)
assert_shows "applier: saved upstream bypasses templates" \
    "$scripts_home/.local/share/caelestia/starship.toml" "$out"

# main and its alias clear every saved choice, not just one flag.
for token in main alt-v2; do
    reset_scripts_state
    seed_state
    apply_quiet --use "$token"
    assert_eq "applier: --use $token clears every saved state file" "" "$(state_files)"
done

reset_scripts_state
apply_quiet --use theme:transit
if [ "$(cat "$scripts_state/theme" 2>/dev/null)" = transit ] && [ -z "$(variant_state_files)" ]; then
    ok "applier: --use theme:<name> persists and clears variant state"
else
    bad "applier: --use theme:<name> state: $(state_files)"
fi

# --refresh must re-render a worn theme with the RUNNING shell's palette, not
# with the theme name that happens to be the second path component.
mkdir -p "$scripts_home/.cache/xenon"
xenon_palette() { # <primary hex>
    jq -n --arg p "$1" '{colors: ({background:"#101010",surface:"#101010",surface_container:"#202020",
        surface_variant:"#303030",on_surface:"#eeeeee",primary:$p,on_primary:"#000000",secondary:"#aaaaaa",
        tertiary:"#bbbbbb",error:"#ff0000",outline:"#777777"} | map_values({dark: .}))}' \
        >"$scripts_home/.cache/xenon/colors.json"
}
reset_scripts_state
xenon_palette "#12ab34"
printf 'xenon\n' >"$scripts_home/.config/hypr/shells/active.conf"
apply_quiet --use theme:transit
sig_before=$(cat "$scripts_state/render/theme/transit/starship.toml.sig" 2>/dev/null || true)
xenon_palette "#fe0dcb"
apply_quiet --refresh
sig_after=$(cat "$scripts_state/render/theme/transit/starship.toml.sig" 2>/dev/null || true)
if [ -n "$sig_before" ] && [ -n "$sig_after" ] && [ "$sig_before" != "$sig_after" ]; then
    ok "applier: --refresh re-renders a theme with the running shell's palette"
else
    bad "applier: --refresh did not re-render the worn theme (before='$sig_before', after='$sig_after')"
fi
printf 'none\n' >"$scripts_home/.config/hypr/shells/active.conf"

# A still-worn legacy render prefix must be refreshed IN PLACE. --refresh never
# moves a link, and render_id_for maps alt-v3 to pixel, whose source now renders
# under pixel/; without an explicit destination the old link stays stale.
reset_scripts_state
rm -f "$scripts_home/.config/starship.toml"
xenon_palette "#12ab34"
printf 'xenon\n' >"$scripts_home/.config/hypr/shells/active.conf"
legacy_worn="$scripts_state/render/alt-v3/xenon/fastfetch"
seed_rc=0
HOME="$scripts_home" TERMINAL_STATE_DIR="$scripts_state" \
TERMINAL_DOTFILES_DIR="$terminal_root" bash -c '
    . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh" || exit 1
    . "'"$REPO_DIR"'/scripts/lib/palette.sh" || exit 1
    . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh" || exit 1
    terminal_render xenon "$TERMINAL_DOTFILES_DIR/_pixel/xenon/fastfetch" || exit 1
    mkdir -p "$TERMINAL_RENDER_DIR/alt-v3/xenon" || exit 1
    mv "$TERMINAL_RENDER_DIR/pixel/xenon/fastfetch" "$TERMINAL_RENDER_DIR/alt-v3/xenon/fastfetch" || exit 1
    for suffix in sig palette; do
        src="$TERMINAL_RENDER_DIR/pixel/xenon/fastfetch.$suffix"
        [ -e "$src" ] && mv "$src" "$TERMINAL_RENDER_DIR/alt-v3/xenon/fastfetch.$suffix"
    done
' || seed_rc=$?
if [ "$seed_rc" -eq 0 ] && [ -f "$legacy_worn/config.jsonc" ]; then
    ok "applier: legacy-prefix link fixture seeded"
else
    bad "applier: could not seed legacy-prefix link fixture (rc=$seed_rc)"
fi
ln -sfn "$legacy_worn" "$scripts_home/.config/fastfetch"
before=$(cat "$legacy_worn/config.jsonc")
link_before=$(readlink -f "$scripts_home/.config/fastfetch")
xenon_palette "#fe0dcb"
apply_quiet --refresh
after=$(cat "$legacy_worn/config.jsonc")
link_after=$(readlink -f "$scripts_home/.config/fastfetch")
if [ "$before" != "$after" ] &&
    printf '%s' "$after" | grep -q '38;2;254;13;203' &&
    [ "$link_before" = "$legacy_worn" ] && [ "$link_after" = "$legacy_worn" ] &&
    [ ! -e "$scripts_state/render/pixel/xenon/fastfetch" ]; then
    ok "applier: --refresh re-renders a legacy-prefix link in place"
else
    bad "applier: --refresh did not refresh the legacy link in place (link $link_before -> $link_after)"
fi
printf 'none\n' >"$scripts_home/.config/hypr/shells/active.conf"

# The preview's choices and sources come from the table too.
help=$(preview_out --variant main --help)
for id in $(terminal_variant_list); do
    assert_shows "preview: --help lists '$id'" "$id" "$help"
done
out=$(preview_out --variant alt-v2 xenon)
assert_shows "preview: --variant alt-v2 resolves to main" "· main ·" "$out"
out=$(preview_out --variant main cykler)
if printf '%s\n' "$out" | grep -q '󰙴.*cykler ·'; then
    ok "preview: cykler dashboard renders with its own identity"
else
    bad "preview: cykler dashboard lost its render identity: $out"
fi

# ── Verdict ────────────────────────────────────────────────────────────────────
if [ "$failures" -eq 0 ]; then
  printf 'variant-registry: all checks passed\n'
  exit 0
fi
printf 'variant-registry: %s failure(s)\n' "$failures"
exit 1
