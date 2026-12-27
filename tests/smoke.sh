#!/bin/bash
# Smoke suite for the dcli scripts. Run from anywhere: bash tests/smoke.sh
#
# Sections:
#   parse — bash -n over scripts/*.sh, scripts/lib/*.sh, scripts/omarchy-shims/**
#   lint  — the repo gate (AGENTS.md → Gates): shellcheck scripts/*.sh with
#           cwd = repo root so .shellcheckrc applies, plus scripts/lib/*.sh
#   lib   — fixture test of shell-common.sh:current_shell() against a temp
#           active.conf (bare name, legacy "source =" line, comments-only,
#           missing file)
#   checkouts — hook-common.sh:local_changes: tracked changes block an update,
#           untracked files and updater-owned patch targets do not (temp repo)
#   registry — dotfiles/hypr/shells/registry parses to the 12 shells in picker
#           order; config-path lookup; an unusable registry fails loudly
#   lifecycle — every registry name has a MATCH_SPECS entry and a launch_<name>
#           in switch-shell.sh, and `switch-shell.sh --dry-run <name>` exits 0
#           and touches nothing (fixture HOME + XDG_RUNTIME_DIR)
#   grub  — the GRUB layer: 42_dcli_shells output through grub-script-check
#           (fixture themes dir + fixture 10_linux), dcli-grub-sync against a
#           fixture staging tree (valid install, hostile inputs refused),
#           install-grub-theme.sh / uninstall-grub-theme.sh into a fixture root,
#           boot-shell.sh consumption rules, the switch-shell.sh hook
#   drift — every modules/*.yaml `dotfiles:` source must be a link-dotfiles.sh
#           TARGETS entry or an ALLOWED_DIVERGENCE entry below
#
# Read-only by design: no dcli/pacman/hyprctl, no live-session contact.

set -u

REPO_DIR=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)
# Pinned path per AGENTS.md → Stack; fall back to PATH for other machines.
SHELLCHECK="${SHELLCHECK:-$HOME/.local/bin/shellcheck}"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; failures=$((failures + 1)); }

in_list() {
    local want="$1" x
    shift
    for x in "$@"; do [ "$x" = "$want" ] && return 0; done
    return 1
}

# ── parse: bash -n over every script ─────────────────────────────────────────
parse_targets=()
for f in "$REPO_DIR"/scripts/*.sh "$REPO_DIR"/scripts/lib/*.sh; do
    parse_targets+=("$f")
done
GRUB_SCRIPTS=("$REPO_DIR/scripts/grub/dcli-grub-sync" "$REPO_DIR/scripts/grub/42_dcli_shells")
parse_targets+=("${GRUB_SCRIPTS[@]}")
SDDM_SYNC="$REPO_DIR/scripts/sddm/dcli-sddm-sync"
parse_targets+=("$SDDM_SYNC")
# omarchy-shims holds extensionless executables, some nested — walk files only
# (the glob also matches a subdirectory, which bash -n cannot parse).
while IFS= read -r -d '' f; do parse_targets+=("$f"); done < <(
    find "$REPO_DIR/scripts/omarchy-shims" -type f -print0
)

# Per-run error file: a fixed name would let two concurrent smoke runs read
# each other's bash -n output.
bashn_err=$(mktemp /tmp/smoke-bashn.XXXXXX)
for f in "${parse_targets[@]}"; do
    if bash -n "$f" 2>"$bashn_err"; then
        ok "bash -n ${f#"$REPO_DIR"/}"
    else
        bad "bash -n ${f#"$REPO_DIR"/}: $(cat "$bashn_err")"
    fi
done
rm -f "$bashn_err"

# ── exec: every entry-point script is executable ─────────────────────────────
# dcli runs hooks directly and update-*.sh exec their setup-*.sh, so a missing
# exec bit is "permission denied" at sync time. setup/update for glyph and ryoku
# were committed 100644 and nothing caught it until 2026-10-31. lib/*.sh is
# sourced, never executed, and is not checked.
for f in "$REPO_DIR"/scripts/*.sh; do
    if [ -x "$f" ]; then
        ok "executable ${f#"$REPO_DIR"/}"
    else
        bad "not executable: ${f#"$REPO_DIR"/} (chmod +x, and commit the mode)"
    fi
done

for f in "${GRUB_SCRIPTS[@]}"; do
    if [ -x "$f" ]; then
        ok "executable ${f#"$REPO_DIR"/}"
    else
        bad "not executable: ${f#"$REPO_DIR"/}"
    fi
done

# ── lint: the shellcheck gate ────────────────────────────────────────────────
if command -v "$SHELLCHECK" >/dev/null 2>&1 || [ -x "$SHELLCHECK" ]; then
    if (
        cd "$REPO_DIR" || exit 1
        # scripts/*.sh is the documented gate; lib/*.sh is the shared-code
        # superset — both must be clean.
        "$SHELLCHECK" scripts/*.sh scripts/lib/*.sh scripts/grub/dcli-grub-sync scripts/grub/42_dcli_shells scripts/sddm/dcli-sddm-sync
    ); then
        ok "shellcheck scripts/*.sh scripts/lib/*.sh scripts/grub/*"
    else
        bad "shellcheck scripts/*.sh scripts/lib/*.sh scripts/grub/*"
    fi
else
    bad "shellcheck not found at $SHELLCHECK or on PATH"
fi

# ── lib: current_shell() fixtures ────────────────────────────────────────────
# current_shell() resolves ACTIVE from $HOME at source time, so point HOME at
# a throwaway tree instead of touching ~/.config/hypr/shells/active.conf.
fixture_home=$(mktemp -d)
trap 'rm -rf "$fixture_home"' EXIT
mkdir -p "$fixture_home/.config/hypr/shells"

expect_current_shell() {
    local desc="$1" content="$2" want="$3" got
    if [ "$content" = MISSING ]; then
        rm -f "$fixture_home/.config/hypr/shells/active.conf"
    else
        printf '%s\n' "$content" >"$fixture_home/.config/hypr/shells/active.conf"
    fi
    got=$(HOME="$fixture_home" bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh"; current_shell')
    if [ "$got" = "$want" ]; then
        ok "current_shell: $desc -> $want"
    else
        bad "current_shell: $desc -> want '$want', got '$got'"
    fi
}

# The four active.conf shapes the parser must handle.
expect_current_shell "bare name" "omarchy" "omarchy"
expect_current_shell 'legacy "source =" line' \
    "source = ~/.config/hypr/shells/end4.conf" "end4"
expect_current_shell "comments-only file" \
    "# Written by switch-shell.sh — do not edit by hand

# nothing active" "none"
expect_current_shell "missing file" MISSING "none"

# ── lib: caelestia / novae variant swap ────────────────────────────────────
# Both run as the Quickshell config "caelestia", so the identity is swapped, not
# duplicated. Fixture HOME: nothing real is touched.
vfx="$fixture_home/variant"
fork_qml="$vfx/.local/share/caelestia-fork/quickshell/caelestia"
fork_conf="$vfx/Projects/shell/real/caelestia-configs"
novae_qml="$vfx/.local/share/novae/prefix/etc/xdg/quickshell/caelestia"
novae_conf="$vfx/.local/share/novae/config"
mkdir -p "$fork_conf" "$novae_qml" "$novae_conf" "$vfx/.config/quickshell/caelestia"
: >"$novae_qml/shell.qml"
echo fork-install >"$vfx/.config/quickshell/caelestia/marker"

# Every call re-sources the library so the path variables resolve off $vfx.
variant_run() {
    HOME="$vfx" bash -c \
        '. "$1/scripts/lib/shell-common.sh" && activate_shell_variant "$2"' _ "$REPO_DIR" "$1" 2>/dev/null
}
variant_link() { readlink -f "$vfx/.config/quickshell/caelestia" 2>/dev/null; }
variant_conf() { readlink -f "$vfx/.config/caelestia" 2>/dev/null; }

if variant_run caelestia &&
    [ -L "$vfx/.config/quickshell/caelestia" ] &&
    [ "$(variant_link)" = "$fork_qml" ] &&
    [ "$(variant_conf)" = "$fork_conf" ] &&
    grep -qx fork-install "$fork_qml/marker"; then
    ok "variant: caelestia parks the real QML dir and links the fork pair"
else
    bad "variant: caelestia did not park/link the fork pair"
fi

if variant_run novae &&
    [ "$(variant_link)" = "$novae_qml" ] &&
    [ "$(variant_conf)" = "$novae_conf" ]; then
    ok "variant: novae retargets both links at its prefix and config dir"
else
    bad "variant: novae did not retarget the pair"
fi

before="$(variant_link)|$(variant_conf)"
if variant_run dms && [ "$(variant_link)|$(variant_conf)" = "$before" ]; then
    ok "variant: a non-caelestia shell leaves the pair alone"
else
    bad "variant: a non-caelestia shell moved the pair"
fi

# A fork installer (install-user.fish / sync-live.sh) replaces the link with a
# real directory; the swap must park it and re-link, never delete it.
rm "$vfx/.config/quickshell/caelestia"
mkdir -p "$vfx/.config/quickshell/caelestia"
echo reinstalled >"$vfx/.config/quickshell/caelestia/marker"
if variant_run novae &&
    grep -qx reinstalled "$fork_qml/marker" &&
    compgen -G "$fork_qml.bak-*" >/dev/null &&
    [ "$(variant_link)" = "$novae_qml" ]; then
    ok "variant: a real directory at the QML link is re-parked, not deleted"
else
    bad "variant: real QML directory was not re-parked"
fi

got=$(HOME="$vfx" bash -c '. "$1/scripts/lib/shell-common.sh"
    variant_targets novae; variant_env novae; variant_targets dms || echo no' _ "$REPO_DIR")
if [ "$(sed -n 1p <<<"$got")" = "$novae_qml|$novae_conf" ] &&
    [ "$(sed -n 2p <<<"$got")" = "$vfx/.local/share/novae/prefix/lib/qt6/qml $vfx/.local/share/novae/prefix/lib/caelestia" ] &&
    [ "$(sed -n 3p <<<"$got")" = no ]; then
    ok "variant: targets and plugin env resolve per variant, others return 1"
else
    bad "variant: variant_targets/variant_env wrong: $got"
fi

# A real directory at the CONFIG link (restored backup, an upstream installer)
# must be preserved and replaced by the variant link — never left in place, which
# would silently keep the other variant's shell.json.
rm "$vfx/.config/caelestia"
mkdir -p "$vfx/.config/caelestia"
echo stale-settings >"$vfx/.config/caelestia/shell.json"
if variant_run novae &&
    [ "$(variant_conf)" = "$novae_conf" ] &&
    compgen -G "$vfx/.config/caelestia.bak-*" >/dev/null &&
    grep -rqx stale-settings "$vfx/.config/caelestia.bak-"*; then
    ok "variant: a real directory at the config link is backed up, not adopted"
else
    bad "variant: real config directory was not backed up"
fi

# A switch to a variant whose dirs are gone must be refused BEFORE the teardown.
rm -rf "$vfx/.local/share/novae/prefix"
got=$(HOME="$vfx" bash -c '. "$1/scripts/lib/shell-common.sh"
    variant_installed novae || echo novae-missing
    variant_installed caelestia && echo fork-ok
    variant_installed dms && echo other-ok' _ "$REPO_DIR")
if [ "$(sed -n 1p <<<"$got")" = novae-missing ] &&
    [ "$(sed -n 2p <<<"$got")" = fork-ok ] &&
    [ "$(sed -n 3p <<<"$got")" = other-ok ]; then
    ok "variant: variant_installed reports a missing variant, others pass"
else
    bad "variant: variant_installed wrong: $got"
fi

# novae's plugin, lib and CLI are part of "installed": a QML tree without
# lib/qt6/qml/Caelestia would start and die with "not a type" after the switch had
# already killed caelestia.
mkdir -p "$vfx/.local/share/novae/prefix/etc/xdg/quickshell/caelestia" \
    "$vfx/.local/share/novae/prefix/lib/qt6/qml" \
    "$vfx/.local/share/novae/prefix/bin"
: >"$vfx/.local/share/novae/prefix/lib/libcaelestia.so.1"
printf '#!/bin/sh\n' >"$vfx/.local/share/novae/prefix/bin/caelestia"
chmod +x "$vfx/.local/share/novae/prefix/bin/caelestia"
got=$(HOME="$vfx" bash -c '. "$1/scripts/lib/shell-common.sh"
    variant_installed novae || echo no-plugin
    mkdir -p "$NOVAE_PREFIX/lib/qt6/qml/Caelestia"
    variant_installed novae && echo installed' _ "$REPO_DIR")
if [ "$(sed -n 1p <<<"$got")" = no-plugin ] &&
    [ "$(sed -n 2p <<<"$got")" = installed ]; then
    ok "variant: novae counts as installed only with its plugin built"
else
    bad "variant: plugin-less novae install was accepted: $got"
fi

# Pre-migration machine: the fork's QML is still a real directory at the link, the
# parked copy does not exist yet. That IS an installed fork — otherwise every
# switch to caelestia is refused until setup-novae.sh has run once.
pre="$fixture_home/pre-migration"
mkdir -p "$pre/.config/quickshell/caelestia" "$pre/Projects/shell/real/caelestia-configs"
echo live-fork >"$pre/.config/quickshell/caelestia/shell.qml"
if HOME="$pre" bash -c '. "$1/scripts/lib/shell-common.sh" && variant_installed caelestia' _ "$REPO_DIR"; then
    ok "variant: a real QML directory counts as an installed caelestia (pre-migration)"
else
    bad "variant: pre-migration caelestia was reported as not installed"
fi

# ── registry: the shell list is a data file ────────────────────────────────
EXPECTED_SHELLS="caelestia novae ambxst dms noctalia end4 end4pc omarchy xenon glyph ryoku nyx serpantinum"
got=$(bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh" && echo "${KNOWN[*]}"')
if [ "$got" = "$EXPECTED_SHELLS" ]; then
    ok "registry: parses to 12 names in order"
else
    bad "registry: want '$EXPECTED_SHELLS', got '$got'"
fi

got=$(HOME=/h bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh" && shell_config_path caelestia && shell_config_path dms')
if [ "$got" = "/h/.local/share/caelestia/hypr/hyprland.lua
/h/.config/hypr/shells/dms/hyprland.lua" ]; then
    ok "registry: shell_config_path resolves ~/ and hypr-relative records"
else
    bad "registry: shell_config_path wrong: $got"
fi

# Fixture registry via SHELL_REGISTRY — the same override path doctor/tests use.
fixture_registry="$fixture_home/registry"
printf '# comment\n\nalpha|shells/alpha/hyprland.lua|a.svg|Alpha\nbeta|~/b/hyprland.lua|b.svg|Beta\n' >"$fixture_registry"
got=$(SHELL_REGISTRY="$fixture_registry" bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh" && echo "${KNOWN[*]}"')
if [ "$got" = "alpha beta" ]; then
    ok "registry: SHELL_REGISTRY fixture, comments and blanks skipped"
else
    bad "registry: fixture parse got '$got'"
fi

if err=$(SHELL_REGISTRY="$fixture_home/nonexistent" bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh"; echo "rc=$? known=${#KNOWN[@]}"' 2>&1) &&
    grep -q 'not readable' <<<"$err" && grep -q 'rc=1 known=0' <<<"$err"; then
    ok "registry: missing file fails loudly with empty KNOWN"
else
    bad "registry: missing-file behaviour wrong: $err"
fi

printf 'broken|only-two\n' >"$fixture_registry"
if SHELL_REGISTRY="$fixture_registry" bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh"' >/dev/null 2>&1; then
    bad "registry: malformed record was accepted"
else
    ok "registry: malformed record rejected"
fi

# ── checkouts: update-shells' dirty gate (hook-common.sh local_changes) ──────
# The gate blocks tracked changes an updater would not restore — not untracked
# files (a fast-forward never deletes them) and not the shell's own patch
# targets (its updater restores those before pulling). Fixture repo.
gate_repo="$fixture_home/gate-repo"
mkdir -p "$gate_repo/config"
printf 'upstream\n' >"$gate_repo/config/Rules.qml"
printf 'upstream\n' >"$gate_repo/other.conf"
git -C "$gate_repo" init -q 2>/dev/null
git -C "$gate_repo" -c user.email=smoke@dcli -c user.name=smoke add -A
git -C "$gate_repo" -c user.email=smoke@dcli -c user.name=smoke commit -qm init
gate_run() {
    bash -c '. "$1/scripts/lib/hook-common.sh" && shift && local_changes "$@"' \
        _ "$REPO_DIR" "$gate_repo" "$@"
}

if [ -z "$(gate_run)" ]; then
    ok "checkouts: a clean checkout has no blocking changes"
else
    bad "checkouts: clean fixture reported changes: $(gate_run)"
fi

printf 'new\n' >"$gate_repo/overview.png"
if [ -z "$(gate_run)" ]; then
    ok "checkouts: untracked files do not block an update"
else
    bad "checkouts: untracked file blocked an update"
fi

printf 'local\n' >>"$gate_repo/config/Rules.qml"
if [ -z "$(gate_run config/Rules.qml)" ]; then
    ok "checkouts: an updater-owned patch target does not block"
else
    bad "checkouts: updater-owned patch target blocked an update"
fi

if grep -q 'config/Rules.qml' <<<"$(gate_run)"; then
    ok "checkouts: the same tracked edit blocks when the updater does not own it"
else
    bad "checkouts: unowned tracked edit was not reported"
fi

printf 'local\n' >>"$gate_repo/other.conf"
if grep -q 'other.conf' <<<"$(gate_run config/Rules.qml)"; then
    ok "checkouts: an unowned tracked change blocks even with owned paths given"
else
    bad "checkouts: unowned tracked change was missed"
fi

# ── lifecycle: switch-shell.sh table covers every registry name ──────────────
SWITCH="$REPO_DIR/scripts/switch-shell.sh"
for name in $EXPECTED_SHELLS; do
    if grep -q "^launch_${name}()" "$SWITCH" && grep -q "^  \[${name}\]=" "$SWITCH"; then
        ok "lifecycle: $name has launch_$name and a MATCH_SPECS entry"
    else
        bad "lifecycle: $name lacks launch_$name or a MATCH_SPECS entry in switch-shell.sh"
    fi
done

# The two caelestia variants must never load each other's plugin: the fork's
# ~/.local/lib/qt6/qml holds its own Caelestia and M3Shapes, which shadow the
# packaged ones novae needs. The 0/1 argument is the inherit flag.
if grep -qx 'launch_caelestia() { launch_caelestia_variant caelestia 1; }' "$SWITCH" &&
    grep -qx 'launch_novae() { launch_caelestia_variant novae 0; }' "$SWITCH"; then
    ok "lifecycle: novae launches without inheriting the fork's plugin path"
else
    bad "lifecycle: novae/caelestia launch inherit flags drifted"
fi

# A terminal/session started under novae carries novae's prefix in PATH,
# QML2_IMPORT_PATH and XDG_DATA_DIRS. Switching to the fork must strip those or
# the fork launch would resolve `caelestia` to novae's v1 CLI (which rejects
# `shell -d`) and load the other variant's plugin.
if grep -qF 'path_without_prefix "${PATH:-}" "$NOVAE_PREFIX"' "$SWITCH" &&
    grep -qF 'path_without_prefix "${QML2_IMPORT_PATH:-}" "$NOVAE_PREFIX"' "$SWITCH"; then
    ok "lifecycle: caelestia launch strips novae's leaked env"
else
    bad "lifecycle: caelestia launch inherits novae's PATH/QML env"
fi

# The v1 C++ CLI owns `shell start -d`; the fork's Python CLI still takes
# `shell -d`. Using the old form under novae prints usage and starts nothing.
if grep -qF 'caelestia shell start -d &' "$SWITCH" &&
    grep -qF 'caelestia shell -d &' "$SWITCH"; then
    ok "lifecycle: novae launch uses the v1 CLI's shell start -d"
else
    bad "lifecycle: novae launch uses a CLI shell syntax the v1 CLI rejects"
fi

# --dry-run must not touch anything: fixture HOME with every shell config
# present, a pre-existing active.conf, and an empty runtime dir (no lock file).
dry_home="$fixture_home/dry"
dry_runtime="$fixture_home/dry-runtime"
mkdir -p "$dry_home/.config/hypr/shells" "$dry_runtime"
for name in $EXPECTED_SHELLS; do
    config=$(HOME="$dry_home" bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh" && shell_config_path '"$name")
    mkdir -p "$(dirname "$config")"
    : >"$config"
done
printf 'omarchy\n' >"$dry_home/.config/hypr/shells/active.conf"
tree_state() { (cd "$dry_home" && find . "$dry_runtime" -printf '%p %s %T@\n' | sort; cat .config/hypr/shells/active.conf); }
before=$(tree_state)
for name in $EXPECTED_SHELLS; do
    if out=$(HOME="$dry_home" XDG_RUNTIME_DIR="$dry_runtime" "$SWITCH" --dry-run "$name" 2>&1) &&
        grep -q "launch_$name" <<<"$out" && [ "$(tree_state)" = "$before" ]; then
        ok "lifecycle: switch-shell.sh --dry-run $name exits 0, touches nothing"
    else
        bad "lifecycle: switch-shell.sh --dry-run $name failed or modified the fixture"
    fi
done

if [ -x "$REPO_DIR/scripts/doctor.sh" ] && "$REPO_DIR/scripts/doctor.sh" --versions | grep -q '^| Hyprland '; then
    ok "doctor.sh --versions prints the stack table"
else
    bad "doctor.sh missing, not executable, or --versions broken"
fi

# ── drift: the variant gate and the novae updater keep their order ─────────
# "is the incoming variant installed?" must run ABOVE the teardown — otherwise a
# variant with no build kills the running shell and leaves the session with none.
guard_line=$(grep -n 'variant_installed "\$SHELL_NAME"' "$SWITCH" | head -1 | cut -d: -f1)
kill_line=$(grep -n '^kill_all_shells$' "$SWITCH" | head -1 | cut -d: -f1)
if [ -n "$guard_line" ] && [ -n "$kill_line" ] && [ "$guard_line" -lt "$kill_line" ]; then
    ok "drift: the not-installed refusal precedes kill_all_shells"
else
    bad "drift: the not-installed refusal is missing or sits after kill_all_shells"
fi

UPDATE_NOVAE="$REPO_DIR/scripts/update-novae.sh"
upd_stop=$(grep -n 'qs -c caelestia kill' "$UPDATE_NOVAE" | head -1 | cut -d: -f1)
upd_verify=$(grep -n 'pgrep -A -f "qs -c caelestia"' "$UPDATE_NOVAE" | tail -1 | cut -d: -f1)
upd_install=$(grep -n 'setup-novae.sh" || exit' "$UPDATE_NOVAE" | head -1 | cut -d: -f1)
if [ -n "$upd_stop" ] && [ -n "$upd_verify" ] && [ -n "$upd_install" ] &&
    [ "$upd_stop" -lt "$upd_verify" ] && [ "$upd_verify" -lt "$upd_install" ] &&
    grep -q 'command -v qs' "$UPDATE_NOVAE"; then
    ok "drift: update-novae stops and confirms the shell is gone before installing"
else
    bad "drift: update-novae can install over a live shell"
fi

# setup-caelestia compares against the variant paths, which live in shell-common.
if grep -qxF '. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1' "$REPO_DIR/scripts/setup-caelestia.sh"; then
    ok "drift: setup-caelestia defines the caelestia variant paths it uses"
else
    bad "drift: setup-caelestia would expand an unbound CAELESTIA_FORK_QML"
fi

# setup-novae seeds hypr-user.lua's plugin env through hl.env. The table form
# inside hl.config is silently ignored, which is what killed every
# Hyprland-spawned novae launch with "ScrollGain is not a type".
SETUP_NOVAE="$REPO_DIR/scripts/setup-novae.sh"
if grep -qF 'hl.env("QML2_IMPORT_PATH", "$PREFIX/lib/qt6/qml")' "$SETUP_NOVAE" &&
    grep -qF 'rewrite_env_block "$CONF_DIR/hypr-user.lua"' "$SETUP_NOVAE"; then
    ok "drift: setup-novae seeds the plugin env through hl.env"
else
    bad "drift: setup-novae would seed the ignored hl.config env table"
fi

# The Hyprland entry re-asserts the active variant's plugin env on every load:
# env keywords survive a reload, so a stale variant path would leak into the
# next shell. Its literals must match variant_env().
HYPR_ENTRY="$REPO_DIR/dotfiles/hypr/hyprland.lua"
entry_env_ok=1
while read -r qml lib; do
    [ -n "$qml" ] || continue
    grep -qF "home .. \"${qml#"$vfx"}\"" "$HYPR_ENTRY" || entry_env_ok=0
    grep -qF "home .. \"${lib#"$vfx"}\"" "$HYPR_ENTRY" || entry_env_ok=0
done < <(HOME="$vfx" bash -c '. "$1/scripts/lib/shell-common.sh"
    variant_env caelestia; variant_env novae' _ "$REPO_DIR")
if [ "$entry_env_ok" = 1 ]; then
    ok "drift: hyprland.lua re-asserts the variant plugin env"
else
    bad "drift: hyprland.lua's plugin env drifted from variant_env()"
fi

# novae: Nexus writes default apps to shell.json and custom bindings to
# hypr-vars.lua; upstream Hyprland never reads either in the form Nexus writes
# them. The dcli overrides route app keybinds through launch-novae-app.sh and
# bind customBinds/customGestures; keep all three pieces wired together.
NOVAE_OVERRIDES="$REPO_DIR/dotfiles/hypr/shells/novae/overrides.lua"
NOVAE_APP="$REPO_DIR/scripts/launch-novae-app.sh"
if grep -qF 'launch-novae-app.sh' "$NOVAE_OVERRIDES" &&
    grep -qF 'customBinds' "$NOVAE_OVERRIDES" &&
    grep -qF 'customGestures' "$NOVAE_OVERRIDES"; then
    ok "drift: novae overrides binds Nexus custom binds/gestures and app launcher"
else
    bad "drift: novae overrides no longer wires Nexus keybinds/default apps"
fi

if command -v jq >/dev/null 2>&1; then
    novae_app_home=$(mktemp -d "$fixture_home/novae-app.XXXXXX")
    mkdir -p "$novae_app_home/.local/share/novae/config" "$novae_app_home/bin"
    printf '#!/bin/sh\necho "xdg-open $*"\n' >"$novae_app_home/bin/xdg-open"
    chmod +x "$novae_app_home/bin/xdg-open"
    printf '{"general":{"apps":{"terminal":["/bin/echo","NOVAE-APP-OK"],"launchPrefix":["/bin/echo","PREFIX"]}}}\n' \
        >"$novae_app_home/.local/share/novae/config/shell.json"
    got=$(HOME="$novae_app_home" "$NOVAE_APP" terminal)
    if [ "$got" = "PREFIX /bin/echo NOVAE-APP-OK" ]; then
        ok "novae-app: reads shell.json default app and launch prefix"
    else
        bad "novae-app: helper output was '$got'"
    fi
    printf '{"general":{"apps":{}}}\n' >"$novae_app_home/.local/share/novae/config/shell.json"
    got=$(HOME="$novae_app_home" PATH="$novae_app_home/bin:$PATH" "$NOVAE_APP" browser)
    if [ "$got" = "xdg-open about:blank" ]; then
        ok "novae-app: empty browser falls back to xdg-open"
    else
        bad "novae-app: empty browser fallback was '$got'"
    fi
else
    ok "novae-app: helper fixture skipped (jq missing)"
fi

# fish is dcli's, and shell-agnostic. It used to source the active shell's
# ~/.config/caelestia/user-config.fish — a dir swapped between caelestia and
# novae — so under novae (whose copy has no user-config.fish) `op`, `ee`,
# `vv` and the fnm hook silently vanished. Keep the personal set in the repo.
FISH_CONFIG="$REPO_DIR/dotfiles/fish/config.fish"
if grep -qE '^[[:space:]]*source .*user-config\.fish' "$FISH_CONFIG"; then
    bad "drift: fish config depends on the active shell's user-config.fish"
else
    ok "drift: fish config does not depend on the active shell's settings dir"
fi
fish_abbr_missing=""
for a in op ee vv bt ff zd hrds reload gcn gf grr wt; do
    grep -qE "^[[:space:]]*abbr ${a} " "$FISH_CONFIG" || fish_abbr_missing="$fish_abbr_missing $a"
done
if [ -z "$fish_abbr_missing" ]; then
    ok "drift: fish config defines the abbrs every shell needs"
else
    bad "drift: fish config is missing abbrs:$fish_abbr_missing"
fi

# ── drift: ryoku's launch is defined once ───────────────────────────────────
# launch-ryoku.sh owns the session PATH; setup-ryoku.sh builds into the same
# directory, and both launch points (login, switch) must go through it.
ryoku_bin_of() { sed -n 's|^RYOKU_BIN_DIR="\$[A-Z_]*HOME\(/[^"]*\)"$|\1|p' "$1"; }
launch_bin=$(ryoku_bin_of "$REPO_DIR/scripts/launch-ryoku.sh")
setup_bin=$(ryoku_bin_of "$REPO_DIR/scripts/setup-ryoku.sh")
if [ -n "$launch_bin" ] && [ "$launch_bin" = "$setup_bin" ]; then
    ok "ryoku bin dir agrees: ~$launch_bin"
else
    bad "ryoku bin dir drift: launch-ryoku.sh '~$launch_bin' vs setup-ryoku.sh '~$setup_bin'"
fi
for caller in dotfiles/hypr/shells/ryoku/hyprland/execs.lua scripts/switch-shell.sh; do
    if grep -q 'launch-ryoku\.sh' "$REPO_DIR/$caller"; then
        ok "$caller launches ryoku via launch-ryoku.sh"
    else
        bad "$caller starts ryoku without launch-ryoku.sh"
    fi
done

# ── drift: modules/*.yaml dotfiles: vs link-dotfiles.sh TARGETS ─────────────
# The YAML `dotfiles:` keys are documentation only — dcli silently ignores
# them and scripts/link-dotfiles.sh does the real linking, so nothing fails
# when they lie. Convert that silent lie into a failing gate.
ALLOWED_DIVERGENCE=(
    wezterm
)
# wezterm (why): dotfiles/wezterm is a SNAPSHOT COPY only. The source of truth
# is the wezterm git repo cloned to ~/.config/wezterm by setup-wezterm.sh —
# linking would shadow that repo (see link-dotfiles.sh header and
# modules/terminal-wezterm.yaml).

targets_line=$(sed -n 's/^TARGETS=(\(.*\))$/\1/p' "$REPO_DIR/scripts/link-dotfiles.sh")
if [ -n "$targets_line" ]; then
    # shellcheck disable=SC2206  # intentional word split of the array literal
    targets=($targets_line)
    ok "link-dotfiles.sh TARGETS parsed: ${targets[*]}"
else
    targets=()
    bad "TARGETS not found in scripts/link-dotfiles.sh"
fi

declared_sources=$(awk '
    indot && /^[^[:space:]]/ { indot = 0 }
    indot && /^  - source:/ {
        src = $0
        sub(/^  - source:[[:space:]]*/, "", src)
        print FILENAME ":" src
    }
    /^dotfiles:[[:space:]]*$/ { indot = 1 }
' "$REPO_DIR"/modules/*.yaml)

if [ -z "$declared_sources" ]; then
    bad "no dotfiles: sources found under modules/ (parser or layout broke?)"
fi

while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    mod=${entry%%:*}
    src=${entry#*:}
    if in_list "$src" "${targets[@]}"; then
        ok "drift: ${mod#"$REPO_DIR"/} source '$src' is linked"
    elif in_list "$src" "${ALLOWED_DIVERGENCE[@]}"; then
        ok "drift: ${mod#"$REPO_DIR"/} source '$src' is an allowed divergence"
    else
        bad "drift: ${mod#"$REPO_DIR"/} source '$src' is in neither link-dotfiles.sh TARGETS nor ALLOWED_DIVERGENCE"
    fi
done <<EOF
$declared_sources
EOF

# ── grub: the bootloader theming layer ──────────────────────────────────────
GRUB_SRC="$REPO_DIR/scripts/grub"
grub_fx="$fixture_home/grub"
mkdir -p "$grub_fx"

# 42_dcli_shells against a fixture themes dir and a fixture 10_linux (the real
# one needs grub-probe and root). The fixture entry mirrors 10_linux's output
# shape: a top-level menuentry, then an Advanced submenu that must be ignored.
mkdir -p "$grub_fx/themes/alpha" "$grub_fx/themes/beta-2" "$grub_fx/themes/active" "$grub_fx/themes/_junk"
for t in alpha beta-2 active _junk; do : >"$grub_fx/themes/$t/theme.txt"; done
printf "alpha · Alpha 'quoted' \$x\n" >"$grub_fx/themes/alpha/title.txt"
cat >"$grub_fx/10_linux" <<'FIXTURE'
#!/bin/sh
cat <<'ENTRIES'
menuentry 'Fixture Linux' --class fixture --class gnu-linux --class gnu --class os $menuentry_id_option 'gnulinux-simple-fx' {
	load_video
	search --no-floppy --fs-uuid --set=root fx
	linux	/@/boot/vmlinuz-fixture root=UUID=fx rw rootflags=subvol=@ quiet 
	initrd	/@/boot/initramfs-fixture.img
}
submenu 'Advanced options' $menuentry_id_option 'gnulinux-advanced-fx' {
	menuentry 'Fixture Linux, fallback' $menuentry_id_option 'fx-fb' {
		linux /boot/fallback
	}
}
ENTRIES
FIXTURE
chmod +x "$grub_fx/10_linux"
grub_d_run() {
    DCLI_GRUB_THEMES_DIR="$grub_fx/themes" DCLI_GRUB_10_LINUX="$grub_fx/10_linux" \
        DCLI_GRUB_THEMES_URI=/@/boot/grub/themes/dcli GRUB_DISTRIBUTOR=Fixture "$GRUB_SRC/42_dcli_shells"
}
grub_d_out=$(grub_d_run)
if grep -q "dcli.shell=alpha\$" <<<"$grub_d_out" && grep -q "dcli.shell=beta-2\$" <<<"$grub_d_out" &&
    ! grep -q '_junk\|dcli-shell-active\|fallback' <<<"$grub_d_out" &&
    grep -q "^	submenu 'alpha · Alpha quoted x'" <<<"$grub_d_out"; then
    ok "grub: 42_dcli_shells emits one boot entry per shell, dcli.shell appended, active/junk skipped"
else
    bad "grub: 42_dcli_shells output wrong: $grub_d_out"
fi
if command -v grub-script-check >/dev/null 2>&1; then
    if grub-script-check <<<"$grub_d_out"; then
        ok "grub: 42_dcli_shells output passes grub-script-check"
    else
        bad "grub: 42_dcli_shells output fails grub-script-check"
    fi
else
    ok "grub: grub-script-check not installed — script check skipped"
fi
rm -f "$grub_fx/10_linux"
printf '#!/bin/sh\necho "nothing useful"\n' >"$grub_fx/10_linux"
chmod +x "$grub_fx/10_linux"
if [ -z "$(grub_d_run)" ]; then
    ok "grub: 42_dcli_shells prints nothing when 10_linux yields no entry"
else
    bad "grub: 42_dcli_shells emitted output without a derivable boot entry"
fi

# dcli-grub-sync: non-root, reading with `env` instead of setpriv, into a
# fixture destination. Same code path as the installed helper otherwise.
staging="$grub_fx/staging"
sync_dest="$grub_fx/dest"
sync_run() {
    DCLI_GRUB_ALLOW_NONROOT=1 DCLI_GRUB_DEST="$sync_dest" DCLI_GRUB_READER=env \
        DCLI_GRUB_MKCONFIG="touch $grub_fx/mkconfig-ran" \
        "$GRUB_SRC/dcli-grub-sync" --user "$(id -un)" --staging "$staging" 2>&1
}
png_bytes() { printf '\x89PNG\r\n\x1a\n\0\0\0\0'; }
jpg_bytes() { printf '\xff\xd8\xff\xe0\0\0'; }
stage_shell() {
    local d="$staging/$1"
    mkdir -p "$d/icons"
    png_bytes >"$d/pane.png"
    png_bytes >"$d/icons/os.png"
    jpg_bytes >"$d/background.jpg"
    printf 'desktop-image: "background.jpg"\n+ boot_menu { left = 10%% }\n' >"$d/theme.txt"
    printf '%s · Fixture\n' "$1" >"$d/title.txt"
    : >"$d/.complete"
}
mkdir -p "$staging/fonts"
printf 'FILE\0\0\0\4PFF2fixture' >"$staging/fonts/fixture.pf2"
printf 'fixture|fixture.pf2|Fixture Regular 22\n' >"$staging/fonts/MANIFEST"
stage_shell alpha
stage_shell beta
echo alpha >"$staging/active"
png_bytes >"$staging/alpha/preview.png"
if out=$(sync_run) && [ -f "$sync_dest/alpha/theme.txt" ] && [ -f "$sync_dest/beta/icons/os.png" ] &&
    [ -f "$sync_dest/active/fixture.pf2" ] && [ -f "$sync_dest/active/theme.txt" ] &&
    [ "$(cat "$sync_dest/active/.dcli-shell")" = alpha ] && [ ! -e "$sync_dest/alpha/preview.png" ] &&
    [ ! -e "$sync_dest/active/MANIFEST" ] &&
    [ ! -e "$sync_dest/alpha/.complete" ] && [ -f "$grub_fx/mkconfig-ran" ] &&
    [ "$(stat -c %a "$sync_dest/alpha/theme.txt")" = 644 ]; then
    ok "grub: dcli-grub-sync installs shells + active/ (fonts merged), previews + font MANIFEST skipped, grub.cfg regenerated"
else
    bad "grub: dcli-grub-sync valid install failed: $out"
fi
rm -f "$grub_fx/mkconfig-ran"
if out=$(sync_run) && [ ! -f "$grub_fx/mkconfig-ran" ]; then
    ok "grub: dcli-grub-sync leaves grub.cfg alone when the shell set is unchanged"
else
    bad "grub: dcli-grub-sync re-ran mkconfig for an unchanged shell set: $out"
fi
rm -rf "$staging/beta"
if out=$(sync_run) && [ ! -e "$sync_dest/beta" ] && [ -f "$grub_fx/mkconfig-ran" ]; then
    ok "grub: dcli-grub-sync drops shells that are no longer staged"
else
    bad "grub: dcli-grub-sync kept a removed shell: $out"
fi

# Hostile or malformed staging must be refused with the previous install intact.
expect_sync_refusal() {
    local desc="$1" before after
    before=$(cd "$sync_dest" && find . -type f -exec cksum {} + | sort)
    if out=$(sync_run); then
        bad "grub: dcli-grub-sync accepted $desc"
    else
        after=$(cd "$sync_dest" && find . -type f -exec cksum {} + | sort)
        if [ "$before" = "$after" ]; then
            ok "grub: dcli-grub-sync refuses $desc, installed tree untouched"
        else
            bad "grub: dcli-grub-sync refused $desc but changed the installed tree"
        fi
    fi
}
ln -s /etc/passwd "$staging/alpha/evil.png"
expect_sync_refusal "a symlink member"
rm -f "$staging/alpha/evil.png"
ln "$staging/alpha/pane.png" "$staging/alpha/hard.png"
expect_sync_refusal "a hardlink member"
rm -f "$staging/alpha/hard.png"
echo "not a png" >"$staging/alpha/fake.png"
expect_sync_refusal "a .png without PNG magic"
rm -f "$staging/alpha/fake.png"
echo '#!/bin/sh' >"$staging/alpha/run.sh"
expect_sync_refusal "a disallowed file type"
rm -f "$staging/alpha/run.sh"
printf 'x: "../../etc/shadow"\n' >>"$staging/alpha/theme.txt"
expect_sync_refusal "a theme.txt reference that escapes its directory"
printf 'desktop-image: "background.jpg"\n' >"$staging/alpha/theme.txt"
mv "$staging/alpha/.complete" "$grub_fx/.complete-held"
expect_sync_refusal "a shell without its .complete marker"
mv "$grub_fx/.complete-held" "$staging/alpha/.complete"
if out=$(sync_run); then
    ok "grub: dcli-grub-sync accepts the staging tree again once it is clean"
else
    bad "grub: dcli-grub-sync rejected a clean tree: $out"
fi
if DCLI_GRUB_ALLOW_NONROOT='' DCLI_GRUB_DEST="$sync_dest" "$GRUB_SRC/dcli-grub-sync" --user "$(id -un)" --staging "$staging" >/dev/null 2>&1; then
    bad "grub: dcli-grub-sync ran without root"
else
    ok "grub: dcli-grub-sync refuses to run without root"
fi

# Wallpaper sources (lib/wallpaper.sh) against a fixture $HOME: every record
# kind, ~ expansion, first-existing-wins fallback, and "no wallpaper".
wp_home="$grub_fx/wp-home"
mkdir -p "$wp_home/pics" "$wp_home/.local/state/caelestia/wallpaper" "$wp_home/.local/state/dms" \
    "$wp_home/.local/state/noctalia" "$wp_home/.local/state/omarchy/current" "$wp_home/.local/state/rice" \
    "$wp_home/.local/share/xenon-shell/Assets"
for f in a b c d x; do png_bytes >"$wp_home/pics/$f.png"; done
echo "$wp_home/pics/a.png" >"$wp_home/.local/state/caelestia/wallpaper/path.txt"
printf '{"wallpaperPath":"%s"}\n' "$wp_home/pics/b.png" >"$wp_home/.local/state/dms/session.json"
printf '[wallpaper]\nx = 1\n\n    [wallpaper.default]\n    path = "%s"\n\n    [wallpaper.last]\n    path = "%s"\n' \
    "$wp_home/pics/a.png" "$wp_home/pics/c.png" >"$wp_home/.local/state/noctalia/settings.toml"
ln -s "$wp_home/pics/d.png" "$wp_home/.local/state/omarchy/current/background"
png_bytes >"$wp_home/.local/share/xenon-shell/Assets/default_wallpaper.png"
# shellcheck disable=SC2088  # the literal ~ is the HOME-relative fixture record under test
echo '~/pics/x.png' >"$wp_home/.local/state/ryoku-wallpaper"
printf '{"wall":""}\n' >"$wp_home/.local/state/rice/glyph.json"
wp_of() { SHELL_WALLPAPER_HOME="$wp_home" bash -c '. "'"$REPO_DIR"'/scripts/lib/wallpaper.sh"; shell_wallpaper "$1"' _ "$1"; }
if [ "$(wp_of caelestia)" = "$wp_home/pics/a.png" ] && [ "$(wp_of dms)" = "$wp_home/pics/b.png" ] &&
    [ "$(wp_of noctalia)" = "$wp_home/pics/c.png" ] && [ "$(wp_of omarchy)" = "$wp_home/pics/d.png" ] &&
    [ "$(wp_of ryoku)" = "$wp_home/pics/x.png" ] &&
    [ "$(wp_of xenon)" = "$wp_home/.local/share/xenon-shell/Assets/default_wallpaper.png" ] &&
    [ -z "$(wp_of glyph)" ] && [ -z "$(wp_of ambxst)" ] && [ -z "$(wp_of no-such-shell)" ]; then
    ok "wallpaper: text/json/toml section/link/~ records resolve; xenon falls back to its default; empty and absent give none"
else
    bad "wallpaper: shell_wallpaper resolved a fixture wrongly"
fi
missing_records=""
mapfile -t registry_shells < <(bash -c '. "'"$REPO_DIR"'/scripts/lib/shell-common.sh" && printf "%s\n" "${KNOWN[@]}"')
[ "${#registry_shells[@]}" -gt 0 ] || missing_records=" (registry unreadable)"
for name in "${registry_shells[@]}"; do
    grep -q "^    \"$name|" "$REPO_DIR/scripts/lib/wallpaper.sh" || missing_records+=" $name"
done
if [ -z "$missing_records" ]; then
    ok "wallpaper: every registry shell has a WALLPAPER_SOURCES record"
else
    bad "wallpaper: no WALLPAPER_SOURCES record for:$missing_records (GRUB would draw a gradient)"
fi

# Per-target override (lib/wallpaper.sh target_wallpaper): follow by default, one
# fixed image for every shell, and a vanished or malformed image follows again.
bw_state="$grub_fx/bw-state"
mkdir -p "$bw_state/dcli"
bw_of() { # <target> <shell>
    SHELL_WALLPAPER_HOME="$wp_home" XDG_STATE_HOME="$bw_state" bash -c \
        '. "'"$REPO_DIR"'/scripts/lib/wallpaper.sh"; target_wallpaper "$1" "$2"' _ "$1" "$2" 2>"$bw_state/stderr"
}
bw_follow_ok=0 bw_fixed_ok=0 bw_gone_ok=0 bw_relative_ok=0 bw_isolated_ok=0
[ "$(bw_of grub dms)" = "$wp_home/pics/b.png" ] && bw_follow_ok=1
printf '%s\n' "$wp_home/pics/c.png" >"$bw_state/dcli/grub-wallpaper"
[ "$(bw_of grub dms)" = "$wp_home/pics/c.png" ] && [ "$(bw_of grub caelestia)" = "$wp_home/pics/c.png" ] && bw_fixed_ok=1
[ "$(bw_of sddm dms)" = "$wp_home/pics/b.png" ] && bw_isolated_ok=1
printf '%s\n' "$wp_home/pics/deleted.png" >"$bw_state/dcli/grub-wallpaper"
[ "$(bw_of grub dms)" = "$wp_home/pics/b.png" ] && grep -q 'not a readable file' "$bw_state/stderr" && bw_gone_ok=1
printf 'pics/c.png\n' >"$bw_state/dcli/grub-wallpaper"
[ "$(bw_of grub dms)" = "$wp_home/pics/b.png" ] && bw_relative_ok=1
if [ "$bw_follow_ok$bw_fixed_ok$bw_isolated_ok$bw_gone_ok$bw_relative_ok" = 11111 ]; then
    ok "wallpaper: target_wallpaper follows by default, applies one fixed image to every shell per target, and falls back when it is gone or relative"
else
    bad "wallpaper: target_wallpaper wrong (follow=$bw_follow_ok fixed=$bw_fixed_ok isolated=$bw_isolated_ok gone=$bw_gone_ok relative=$bw_relative_ok)"
fi
setter="$REPO_DIR/scripts/set-boot-wallpaper.sh"
if ! XDG_STATE_HOME="$bw_state" "$setter" bogus follow >/dev/null 2>&1 &&
    ! XDG_STATE_HOME="$bw_state" "$setter" grub "$wp_home/pics/nope.png" >/dev/null 2>&1 &&
    [ "$(XDG_STATE_HOME="$bw_state" "$setter" grub --status)" = "grub: pics/c.png" ]; then
    ok "wallpaper: set-boot-wallpaper.sh rejects an unknown target and a missing image without touching the setting"
else
    bad "wallpaper: set-boot-wallpaper.sh accepted bad input or changed the setting"
fi

# Installer + shared status helper in a fixture root (no systemctl, no sync, no
# grub-mkconfig under DCLI_INSTALL_ROOT).
inst_root="$grub_fx/root"
mkdir -p "$inst_root/etc/default"
printf 'GRUB_TIMEOUT=5\nGRUB_THEME=/boot/grub/themes/old/theme.txt\n' >"$inst_root/etc/default/grub"
installer="$REPO_DIR/scripts/install-grub-theme.sh"
uninstaller="$REPO_DIR/scripts/uninstall-grub-theme.sh"
grub_problems() { DCLI_INSTALL_ROOT="$inst_root" bash -c '. "'"$REPO_DIR"'/scripts/lib/grub-common.sh"; grub_integration_problems'; }
if [ -n "$(grub_problems)" ]; then
    ok "grub: status helper reports a missing install"
else
    bad "grub: status helper called an empty root current"
fi
if DCLI_INSTALL_ROOT="$inst_root" "$installer" >/dev/null 2>&1 &&
    cmp -s "$inst_root/usr/local/libexec/dcli-grub-sync" "$GRUB_SRC/dcli-grub-sync" &&
    cmp -s "$inst_root/etc/grub.d/42_dcli_shells" "$GRUB_SRC/42_dcli_shells" &&
    grep -q "^ExecStart=/usr/local/libexec/dcli-grub-sync --user $(id -un) --staging $REPO_DIR/state/grub-theme\$" \
        "$inst_root/etc/systemd/system/dcli-grub-theme.service" &&
    grep -q '^GRUB_THEME="/boot/grub/themes/dcli/active/theme.txt"$' "$inst_root/etc/default/grub" &&
    [ "$(grep -c '^GRUB_THEME=' "$inst_root/etc/default/grub")" = 1 ] &&
    ! grep -q '@[A-Z]*@' "$inst_root"/etc/systemd/system/dcli-grub-theme.*; then
    ok "grub: installer lays out helper, grub.d script, substituted units, one GRUB_THEME line"
else
    bad "grub: installer fixture run failed or produced a wrong layout"
fi
units="$inst_root/user-units"
if grep -qx "ExecStart=$REPO_DIR/scripts/render-grub-theme.sh --changed all" "$units/dcli-grub-render.service" &&
    [ "$(grep -c '^PathChanged=' "$units/dcli-grub-render.path")" = "$(($(DCLI_INSTALL_ROOT="$inst_root" bash -c '. "'"$REPO_DIR"'/scripts/lib/wallpaper.sh"; wallpaper_state_files' | wc -l) + 1))" ] &&
    grep -qx "PathChanged=${XDG_STATE_HOME:-$HOME/.local/state}/dcli/grub-wallpaper" "$units/dcli-grub-render.path" &&
    ! grep -q '@[A-Z_]*@' "$units"/dcli-grub-render.*; then
    ok "grub: installer writes the user render units, one PathChanged per wallpaper state file plus the grub-wallpaper setting"
else
    bad "grub: user render units missing, unsubstituted or not watching every wallpaper state file"
fi
if [ -z "$(grub_problems)" ]; then
    ok "grub: status helper calls the installed fixture current"
else
    bad "grub: status helper still reports problems: $(grub_problems)"
fi
if DCLI_INSTALL_ROOT="$inst_root" "$installer" >/dev/null 2>&1 &&
    [ "$(cat "$inst_root/var/lib/dcli-grub/previous-grub-theme")" = 'GRUB_THEME=/boot/grub/themes/old/theme.txt' ] &&
    [ "$(grep -c '^GRUB_THEME=' "$inst_root/etc/default/grub")" = 1 ]; then
    ok "grub: a re-install keeps the remembered pre-install GRUB_THEME"
else
    bad "grub: a re-install overwrote the remembered GRUB_THEME or duplicated the line"
fi
if DCLI_INSTALL_ROOT="$inst_root" "$uninstaller" >/dev/null 2>&1 &&
    [ ! -e "$inst_root/usr/local/libexec/dcli-grub-sync" ] && [ ! -e "$inst_root/etc/grub.d/42_dcli_shells" ] &&
    [ ! -e "$inst_root/etc/systemd/system/dcli-grub-theme.path" ] &&
    [ ! -e "$inst_root/user-units/dcli-grub-render.path" ] &&
    grep -qx 'GRUB_THEME=/boot/grub/themes/old/theme.txt' "$inst_root/etc/default/grub"; then
    ok "grub: uninstaller removes everything and restores the previous GRUB_THEME"
else
    bad "grub: uninstaller left files behind or lost the previous GRUB_THEME"
fi
for script in "$installer" "$uninstaller"; do
    if DCLI_INSTALL_ROOT="$inst_root" "$script" --bogus >/dev/null 2>&1; then
        bad "grub: ${script##*/} accepted an unknown argument"
    else
        ok "grub: ${script##*/} rejects an unknown argument"
    fi
done
if [ "$(DCLI_INSTALL_ROOT="$inst_root" bash -c '. "'"$REPO_DIR"'/scripts/lib/grub-common.sh"; grub_module_packages' | head -n1)" = grub ]; then
    ok "grub: grub_module_packages reads modules/grub-theme.yaml"
else
    bad "grub: grub_module_packages returned nothing from modules/grub-theme.yaml"
fi
for unit in dcli-grub-theme.path dcli-grub-theme.service; do
    if grep -q '@STAGING@' "$GRUB_SRC/$unit"; then
        ok "grub: unit template $unit carries its @STAGING@ placeholder"
    else
        bad "grub: unit template $unit lost its @STAGING@ placeholder"
    fi
done

# boot-shell.sh: run from a copy next to a stub switch-shell.sh so a real
# switch can never fire. Fixture registry, cmdline, boot id and state dir.
bs_dir="$grub_fx/bootshell"
mkdir -p "$bs_dir/scripts" "$bs_dir/home/.config/hypr/shells"
cp "$REPO_DIR/scripts/boot-shell.sh" "$bs_dir/scripts/"
cp -r "$REPO_DIR/scripts/lib" "$bs_dir/scripts/lib"
printf '#!/bin/bash\necho "$1" >>"%s/switched"\n' "$bs_dir" >"$bs_dir/scripts/switch-shell.sh"
chmod +x "$bs_dir/scripts/"*.sh
printf 'alpha|a|a.svg|A\nbeta|b|b.svg|B\n' >"$bs_dir/registry"
printf 'alpha\n' >"$bs_dir/home/.config/hypr/shells/active.conf"
boot_shell_run() {
    printf '%s\n' "$1" >"$bs_dir/cmdline"
    printf '%s\n' "$2" >"$bs_dir/bootid"
    HOME="$bs_dir/home" SHELL_REGISTRY="$bs_dir/registry" DCLI_CMDLINE_FILE="$bs_dir/cmdline" \
        DCLI_BOOT_ID_FILE="$bs_dir/bootid" DCLI_BOOT_STATE_DIR="$bs_dir/state" DCLI_BOOT_SHELL_NO_WAIT=1 \
        "$bs_dir/scripts/boot-shell.sh" 2>/dev/null
}
boot_shell_run "quiet dcli.shell=beta" boot-1
boot_shell_run "quiet dcli.shell=beta" boot-1
if [ "$(cat "$bs_dir/switched" 2>/dev/null)" = beta ]; then
    ok "boot-shell: dcli.shell=beta switches once per boot id"
else
    bad "boot-shell: expected exactly one switch to beta, got '$(cat "$bs_dir/switched" 2>/dev/null)'"
fi
rm -f "$bs_dir/switched"
boot_shell_run "dcli.shell=beta" boot-2
rm -f "$bs_dir/switched"
boot_shell_run "dcli.shell=alpha" boot-3
boot_shell_run "dcli.shell=nonsense" boot-4
boot_shell_run "quiet" boot-5
if [ ! -e "$bs_dir/switched" ] && [ "$(cat "$bs_dir/state/boot-shell")" = boot-4 ]; then
    ok "boot-shell: current, unknown and absent parameters switch nothing; consumption recorded"
else
    bad "boot-shell: switched when it should not have"
fi

# switch-shell.sh: the detached non-fatal render hook, skip switch, plan line.
HOOK="$REPO_DIR/scripts/switch-shell.sh"
if grep -q '^grub_theme_render "\$SHELL_NAME"$' "$HOOK" && grep -q 'DCLI_SKIP_GRUB_THEME' "$HOOK" &&
    grep -q 'setsid -f "\$GRUB_RENDERER" --active' "$HOOK" &&
    out=$(HOME="$dry_home" XDG_RUNTIME_DIR="$dry_runtime" "$HOOK" --dry-run omarchy 2>&1) &&
    grep -q 'grub theme (detached, non-fatal)' <<<"$out"; then
    ok "grub: switch-shell.sh renders the GRUB theme detached and non-fatal; dry-run plan lists it"
else
    bad "grub: switch-shell.sh GRUB hook or dry-run plan line missing"
fi

# Hyprland entry point: boot-shell.sh is launched from hyprland.start only.
if [ "$(grep -c 'exec_cmd.*boot-shell.sh' "$REPO_DIR/dotfiles/hypr/hyprland.lua")" = 1 ] &&
    grep -B1 'exec_cmd.*boot-shell.sh' "$REPO_DIR/dotfiles/hypr/hyprland.lua" | grep -q 'hl.on("hyprland.start"'; then
    ok "grub: hyprland.lua starts boot-shell.sh from hyprland.start (not on reload)"
else
    bad "grub: hyprland.lua does not launch boot-shell.sh from hl.on(\"hyprland.start\")"
fi

# ── sddm: the login-screen theming layer ────────────────────────────────────
sddm_fx="$fixture_home/sddm"
mapfile -t SDDM_SHELLS < <(grep -v '^[[:space:]]*\(#.*\)\?$' "$REPO_DIR/dotfiles/hypr/shells/registry" | cut -d'|' -f1)
mkdir -p "$sddm_fx/home/.local/state/dcli"
if command -v magick >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    # Render every shell into a fixture stage with an empty HOME: no live palette
    # files, no wallpapers -> the static fallbacks and generated background.
    if HOME="$sddm_fx/home" SHELL_WALLPAPER_HOME="$sddm_fx/home" DCLI_SDDM_STAGE="$sddm_fx/stage" \
        "$REPO_DIR/scripts/render-sddm-theme.sh" --active glyph all >/dev/null 2>&1 &&
        [ "$(cat "$sddm_fx/stage/active")" = glyph ] && [ -f "$sddm_fx/stage/.stamp" ] &&
        [ "$(find "$sddm_fx/stage" -name .complete | wc -l)" -eq "${#SDDM_SHELLS[@]}" ]; then
        ok "sddm: renderer stages every registry shell and the active file"
    else
        bad "sddm: renderer did not stage every shell"
    fi
    # One fixed image behind every shell, then back to each shell's own.
    sddm_state="$sddm_fx/home/.local/state"
    magick -size 64x64 xc:'#ff0000' "$sddm_fx/fixed.png"
    is_red() { [ "$(magick "$1" -format '%[fx:(u.r>0.9&&u.g<0.1)?1:0]' info:)" = 1 ]; }
    sddm_render_changed() {
        HOME="$sddm_fx/home" XDG_STATE_HOME="$sddm_state" SHELL_WALLPAPER_HOME="$sddm_fx/home" \
            DCLI_SDDM_STAGE="$sddm_fx/stage" "$REPO_DIR/scripts/render-sddm-theme.sh" --active glyph --changed all >/dev/null 2>&1
    }
    printf '%s\n' "$sddm_fx/fixed.png" >"$sddm_state/dcli/sddm-wallpaper"
    sddm_render_changed
    fixed_hit=0
    is_red "$sddm_fx/stage/ambxst/background.jpg" && is_red "$sddm_fx/stage/xenon/background.jpg" && fixed_hit=1
    printf 'follow\n' >"$sddm_state/dcli/sddm-wallpaper"
    sddm_render_changed
    if [ "$fixed_hit" = 1 ] && ! is_red "$sddm_fx/stage/ambxst/background.jpg"; then
        ok "sddm: a fixed image becomes every shell's background and 'follow' restores the shell's own on the next --changed render"
    else
        bad "sddm: fixed-image render wrong (fixed=$fixed_hit)"
    fi
    if grep -q '^primary=#d71921' "$sddm_fx/stage/glyph/theme.conf.user"; then
        ok "sddm: glyph keeps its fixed palette"
    else
        bad "sddm: glyph palette wrong"
    fi
    # Sync into a fixture themes root, reading as ourselves.
    for n in "${SDDM_SHELLS[@]}"; do mkdir -p "$sddm_fx/themes/dcli-$n"; done
    sync_run() {
        DCLI_SDDM_ALLOW_NONROOT=1 DCLI_SDDM_READER=env DCLI_SDDM_THEMES_DIR="$sddm_fx/themes" \
            DCLI_SDDM_CONF_DIR="$sddm_fx/conf.d" DCLI_SDDM_GREETER_CACHE="$sddm_fx/cache" \
            "$SDDM_SYNC" --user "$(id -un)" --staging "$sddm_fx/stage" 2>&1
    }
    if sync_run >/dev/null && grep -qx 'Current=dcli-glyph' "$sddm_fx/conf.d/zz-dcli-theme.conf" &&
        [ -f "$sddm_fx/themes/dcli-xenon/theme.conf.user" ] && [ -f "$sddm_fx/themes/dcli-xenon/assets/background.jpg" ]; then
        ok "sddm: sync installs data into every theme and writes Current="
    else
        bad "sddm: sync failed on a valid staging tree"
    fi
    # Hostile staging: a symlink, a bad conf line and a non-JPEG must each be refused.
    printf 'Exec=/bin/evil\nx="$(id)"\n' >"$sddm_fx/stage/xenon/theme.conf.user"
    printf 'notajpeg' >"$sddm_fx/stage/ambxst/background.jpg"
    out=$(sync_run) && rc=0 || rc=$?
    if [ "$rc" -ne 0 ] && grep -q 'xenon: theme.conf.user missing or invalid' <<<"$out" &&
        grep -q 'ambxst: background.jpg missing or not a JPEG' <<<"$out" &&
        ! grep -q evil "$sddm_fx/themes/dcli-xenon/theme.conf.user"; then
        ok "sddm: sync refuses a hostile conf line and a fake JPEG, keeps the old data"
    else
        bad "sddm: sync accepted hostile staging: $out"
    fi
    ln -sf /etc/passwd "$sddm_fx/stage/dms/background.jpg"
    if out=$(sync_run); then
        bad "sddm: sync accepted a staging tree holding a symlink"
    elif grep -q 'members other than files and directories' <<<"$out"; then
        ok "sddm: sync refuses a whole staging tree that carries a symlink"
    else
        bad "sddm: symlink refusal had the wrong reason: $out"
    fi
    # Installer + uninstaller into a fixture root.
    inst_root="$sddm_fx/root"
    if DCLI_INSTALL_ROOT="$inst_root" "$REPO_DIR/scripts/install-sddm-theme.sh" >/dev/null 2>&1 &&
        [ -f "$inst_root/usr/share/sddm/themes/dcli-omarchy/entry.png" ] &&
        [ -f "$inst_root/usr/share/sddm/themes/dcli-xenon/components/Palette.qml" ] &&
        [ -f "$inst_root/usr/share/sddm/themes/dcli-caelestia/components/Greeting.qml" ] &&
        grep -qx "ExecStart=$REPO_DIR/scripts/render-sddm-theme.sh --changed all" "$inst_root/user-units/dcli-sddm-render.service" &&
        grep -qx "PathChanged=${XDG_STATE_HOME:-$HOME/.local/state}/dcli/sddm-wallpaper" "$inst_root/user-units/dcli-sddm-render.path" &&
        ! grep -q '@[A-Z_]*@' "$inst_root"/user-units/dcli-sddm-render.* &&
        grep -qxF "PathChanged=$(readlink -m "$REPO_DIR/state/sddm-theme")/.stamp" "$inst_root/etc/systemd/system/dcli-sddm-theme.path" &&
        DCLI_INSTALL_ROOT="$inst_root" "$REPO_DIR/scripts/uninstall-sddm-theme.sh" >/dev/null 2>&1 &&
        [ ! -e "$inst_root/usr/share/sddm/themes/dcli-xenon" ] &&
        [ ! -e "$inst_root/user-units/dcli-sddm-render.path" ]; then
        ok "sddm: installer lays down one theme per shell + root and user units; uninstaller removes them"
    else
        bad "sddm: install/uninstall into a fixture root failed"
    fi
else
    ok "sddm: skipped (imagemagick or jq missing)"
fi
if grep -q 'sddm_theme_render "\$SHELL_NAME"' "$REPO_DIR/scripts/switch-shell.sh" &&
    "$REPO_DIR/scripts/switch-shell.sh" --dry-run glyph 2>/dev/null | grep -q '^sddm theme (detached'; then
    ok "sddm: switch-shell.sh renders the SDDM theme detached; dry-run plan lists it"
else
    bad "sddm: switch-shell.sh SDDM hook or dry-run plan line missing"
fi

# ── terminal: the declarative variant registry (focused gate) ─────────────────
if t_variants=$(bash "$REPO_DIR/tests/variant-registry.sh" 2>&1); then
    ok "terminal: variant registry focused gate passes"
else
    bad "terminal: variant registry gate: $t_variants"
fi

# ── terminal: every shell has a prompt and a fastfetch config ────────────────
# Static: each registry shell resolves to an upstream path (read live from its
# checkout) or a committed dotfiles/terminal template. Every template (main,
# _alt, _pixel, _legacy and _themes) must render with nothing left unfilled and
# yield configs fastfetch and starship accept; a live palette file must reach
# the rendered output, and
# --refresh must pick up a palette change. apply-terminal-theme.sh retargets
# fixture links without touching real files, and backs up (never deletes) a real
# file in the way. All rendering goes to a fixture TERMINAL_STATE_DIR, never the
# repo's state/.
terminal_missing=""
for name in "${registry_shells[@]}"; do
    for tool in starship fastfetch; do
        has=$(bash -c '. "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh"
            if [ "'"$tool"'" = starship ]; then
                [ -n "${UPSTREAM_STARSHIP['"$name"']:-}" ] || [ -f "$TERMINAL_DOTFILES_DIR/'"$name"'/starship.toml" ] && echo y
            else
                [ -n "${UPSTREAM_FASTFETCH['"$name"']:-}" ] || [ -f "$TERMINAL_DOTFILES_DIR/'"$name"'/fastfetch/config.jsonc" ] && echo y
            fi')
        [ "$has" = y ] || terminal_missing="$terminal_missing $name/$tool"
    done
done
if [ -z "$terminal_missing" ]; then
    ok "terminal: every registry shell has a starship and a fastfetch source"
else
    bad "terminal: no source for:$terminal_missing"
fi

# The main layer is ours for every shell, unlike _alt which may defer upstream.
terminal_main_missing=""
for name in "${registry_shells[@]}"; do
    for tool in starship fastfetch; do
        if [ "$tool" = starship ]; then
            path="$REPO_DIR/dotfiles/terminal/$name/starship.toml"
        else
            path="$REPO_DIR/dotfiles/terminal/$name/fastfetch/config.jsonc"
        fi
        [ -f "$path" ] || terminal_main_missing="$terminal_main_missing $name/$tool"
    done
done
if [ -z "$terminal_main_missing" ]; then
    ok "terminal: every registry shell has a main starship and fastfetch config"
else
    bad "terminal: no main source for:$terminal_main_missing"
fi
# Pixel keeps main's modules with a pixel logo. Caelestia and novae are the
# exception: their main is the _alt dashboard, while their pixel greetings keep
# the notch layout, so they cannot match.
terminal_pixel_drift=""
for name in "${registry_shells[@]}"; do
    case "$name" in
        caelestia | novae) continue ;;
    esac
    main_dir="$REPO_DIR/dotfiles/terminal/$name/fastfetch"
    pixel_dir="$REPO_DIR/dotfiles/terminal/_pixel/$name/fastfetch"
    if [ ! -f "$pixel_dir/config.jsonc" ] || [ ! -f "$pixel_dir/logo.txt" ] || [ ! -f "$main_dir/logo.png" ]; then
        terminal_pixel_drift="$terminal_pixel_drift $name(missing)"
        continue
    fi
    if ! diff -q <(grep -v '^//' "$main_dir/config.jsonc" | jq -S 'del(.logo)') \
        <(grep -v '^//' "$pixel_dir/config.jsonc" | jq -S 'del(.logo)') >/dev/null; then
        terminal_pixel_drift="$terminal_pixel_drift $name(drift)"
    fi
done
if [ -z "$terminal_pixel_drift" ]; then
    ok "terminal: every pixel greeting matches main apart from its pixel logo (caelestia/novae exempt: main is the alt dashboard)"
else
    bad "terminal: pixel out of step with main:$terminal_pixel_drift (caelestia/novae exempt: main is the alt dashboard)"
fi
# fish_greeting treats a caelestia config with `"logo": null` as upstream and
# prints its own banner first; the main cover must not match that probe.
if grep -q '"logo": null' "$REPO_DIR/dotfiles/terminal/caelestia/fastfetch/config.jsonc"; then
    bad "terminal: caelestia main would trigger fish_greeting's upstream banner"
else
    ok "terminal: caelestia main owns its greeting (no upstream banner probe)"
fi

t_home="$fixture_home/term"
t_state="$fixture_home/term-state"
mkdir -p "$t_home/.config/hypr/shells"
# render_all: every template with the fixture home's palette; prints failures.
t_render_all=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" bash -c '
    . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh" && . "'"$REPO_DIR"'/scripts/lib/palette.sh" &&
    . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh" || exit 1
    for src in "$TERMINAL_DOTFILES_DIR"/*/starship.toml "$TERMINAL_DOTFILES_DIR"/*/fastfetch \
               "$TERMINAL_DOTFILES_DIR"/_alt/*/starship.toml "$TERMINAL_DOTFILES_DIR"/_alt/*/fastfetch \
               "$TERMINAL_DOTFILES_DIR"/_pixel/*/starship.toml "$TERMINAL_DOTFILES_DIR"/_pixel/*/fastfetch \
               "$TERMINAL_DOTFILES_DIR"/_legacy/*/starship.toml "$TERMINAL_DOTFILES_DIR"/_legacy/*/fastfetch \
               "$TERMINAL_DOTFILES_DIR"/_themes/*/starship.toml "$TERMINAL_DOTFILES_DIR"/_themes/*/fastfetch; do
        [ -e "$src" ] || continue
        rel=${src#"$TERMINAL_DOTFILES_DIR"/}
        shell=${rel%%/*}
        case "$shell" in _alt|_pixel|_legacy) shell=${rel#*/}; shell=${shell%%/*} ;; _themes) shell=xenon ;; esac
        terminal_render "$shell" "$src" 2>/dev/null || { echo "render:$rel"; continue; }
        # The alt dashboard serves caelestia and novae; the shell hint keeps
        # its render under main/<shell> rather than alt/<shell>.
        out=$(terminal_rendered_path "$src" "$shell")
        grep -rIq "{{" "$out" && echo "unfilled:$rel"
        if [ -d "$out" ]; then
            command -v fastfetch >/dev/null 2>&1 || continue
            logo="$out/logo.txt"; [ -f "$out/logo.png" ] && logo="$out/logo.png"
            logo_args=(--logo "$logo")
            # A live-art theme paints its logo at greeting time: before the first paint fastfetch falls back to the distro logo.
            [ -f "$out/live-art" ] && logo_args=()
            [ -f "$logo" ] || [ -f "$out/live-art" ] || { echo "no-logo:$rel"; continue; }
            [ -z "$(fastfetch -c "$out/config.jsonc" "${logo_args[@]}" --pipe true 2>&1 >/dev/null)" ] || echo "fastfetch:$rel"
        else
            command -v starship >/dev/null 2>&1 || continue
            if grep -q "^\[cmd_duration\]" "$out" && ! grep -q "\$cmd_duration" "$out"; then
                echo "cmd-duration:$rel"
            fi
            STARSHIP_CONFIG="$out" starship prompt --status=1 --cmd-duration=5000 2>&1 | grep -qi "warn\|error" && echo "starship:$rel"
        fi
    done' 2>&1)
if [ -z "$t_render_all" ]; then
    ok "terminal: every template renders cleanly (fastfetch + starship accept the output)"
else
    bad "terminal: template problems: $(echo "$t_render_all" | tr '\n' ' ')"
fi

# A live palette must reach the rendered prompt, and --refresh must follow it.
xenon_palette() { # <primary hex> [home, default $t_home]
    local home="${2:-$t_home}"
    mkdir -p "$home/.cache/xenon"
    jq -n --arg p "$1" '{colors: ({background:"#101010",surface:"#101010",surface_container:"#202020",
        surface_variant:"#303030",on_surface:"#eeeeee",primary:$p,on_primary:"#000000",secondary:"#aaaaaa",
        tertiary:"#bbbbbb",error:"#ff0000",outline:"#777777"} | map_values({dark: .}))}' >"$home/.cache/xenon/colors.json"
}
printf 'xenon\n' >"$t_home/.config/hypr/shells/active.conf"
printf 'user prompt\n' >"$t_home/.config/starship.toml"
xenon_palette "#12ab34"
t_apply() { HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" "$@" >/dev/null 2>&1; }
if t_apply xenon &&
    [ -L "$t_home/.config/starship.toml" ] &&
    [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/xenon/starship.toml" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_state/render/main/xenon/fastfetch" ] &&
    grep -q 'user prompt' "$t_home"/.config/starship.toml.bak-* &&
    grep -q '#12ab34' "$t_home/.config/starship.toml" &&
    t_apply noctalia &&
    [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/noctalia/starship.toml" ]; then
    ok "terminal: apply renders with the live palette, links, backs up a real file, retargets"
else
    bad "terminal: apply-terminal-theme.sh fixture run failed"
fi
t_apply xenon
xenon_palette "#fe0dcb"
if t_apply --refresh && grep -q '#fe0dcb' "$t_home/.config/starship.toml"; then
    ok "terminal: --refresh re-renders when the shell's palette changes"
else
    bad "terminal: --refresh did not pick up the new palette"
fi
t_apply --pixel xenon
xenon_palette "#0af00d"
t_pixel_sig=$(cat "$t_state/render/pixel/xenon/fastfetch.sig" 2>/dev/null || true)
if [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/xenon/starship.toml" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_state/render/pixel/xenon/fastfetch" ] &&
    [ -n "$t_pixel_sig" ] && t_apply --refresh &&
    [ "$(cat "$t_state/render/pixel/xenon/fastfetch.sig" 2>/dev/null)" != "$t_pixel_sig" ]; then
    ok "terminal: --refresh follows a pixel link"
else
    bad "terminal: --refresh did not follow the pixel link"
fi
# An old render/alt-v3/ link keeps working: --refresh writes back through the
# link instead of moving it to the new pixel prefix.
t_old_prefix="$t_state/render/alt-v3/xenon/fastfetch"
mkdir -p "${t_old_prefix%/*}"
mv "$t_state/render/pixel/xenon/fastfetch" "$t_old_prefix"
for suffix in sig palette; do
    [ -e "$t_state/render/pixel/xenon/fastfetch.$suffix" ] &&
        mv "$t_state/render/pixel/xenon/fastfetch.$suffix" "$t_old_prefix.$suffix"
done
ln -sfn "$t_old_prefix" "$t_home/.config/fastfetch"
t_old_sig=$(cat "$t_old_prefix.sig")
xenon_palette "#7c1de0"
if [ -n "$t_old_sig" ] && t_apply --refresh &&
    [ "$(cat "$t_old_prefix.sig")" != "$t_old_sig" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_old_prefix" ] &&
    [ ! -e "$t_state/render/pixel/xenon/fastfetch" ]; then
    ok "terminal: --refresh re-renders an old alt-v3 link in place"
else
    bad "terminal: --refresh did not refresh the old alt-v3 link in place"
fi
# The old prefix was only a fixture; leaving it behind would make later legs
# look like a stale link survived a switch.
rm -rf "$t_old_prefix" "$t_old_prefix.sig" "$t_old_prefix.palette"
t_apply xenon
if [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/xenon/starship.toml" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_state/render/main/xenon/fastfetch" ]; then
    ok "terminal: --pixel is one switch, then the plain config returns"
else
    bad "terminal: --pixel did not return to the main config"
fi
t_alt=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" --dry-run --alt caelestia 2>&1)
# Caelestia's alt is its main dashboard, so both resolve under the main prefix.
if grep -q "render/main/caelestia/starship.toml" <<<"$t_alt" && grep -q "render/main/caelestia/fastfetch" <<<"$t_alt"; then
    ok "terminal: --alt resolves the opt-in alternates"
else
    bad "terminal: --alt did not pick _alt/caelestia: $t_alt"
fi
t_alt2=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" --dry-run --alt-v2 caelestia 2>&1)
if grep -q "render/main/caelestia/starship.toml" <<<"$t_alt2" && grep -q "render/main/caelestia/fastfetch" <<<"$t_alt2"; then
    ok "terminal: the --alt-v2 alias resolves the main configs"
else
    bad "terminal: --alt-v2 did not alias main: $t_alt2"
fi
# (re-applying caelestia after --use upstream fails here by design: the fixture
# has no caelestia checkout, so the link is left alone and the exit is non-zero)
printf 'caelestia\n' >"$t_home/.config/hypr/shells/active.conf"
if t_apply --use pixel && [ -e "$t_state/prefer-pixel" ] && [ ! -e "$t_state/prefer-alt" ] &&
    [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/caelestia/starship.toml" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_state/render/pixel/caelestia/fastfetch" ] &&
    t_apply noctalia && [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/noctalia/starship.toml" ] &&
    t_apply --use alt && [ -e "$t_state/prefer-alt" ] && [ ! -e "$t_state/prefer-pixel" ] &&
    [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/caelestia/starship.toml" ] &&
    t_apply noctalia && [ "$(readlink -f "$t_home/.config/starship.toml")" = "$t_state/render/main/noctalia/starship.toml" ] &&
    { t_apply --use upstream || true; } && [ ! -e "$t_state/prefer-alt" ] && [ ! -e "$t_state/prefer-pixel" ]; then
    ok "terminal: --use pixel persists, --use alt supersedes it, --use upstream ends both"
else
    bad "terminal: --use pixel|alt|upstream did not persist or reset"
fi
t_pixel=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" --dry-run --pixel caelestia 2>&1)
if grep -q "render/main/caelestia/starship.toml" <<<"$t_pixel" && grep -q "render/pixel/caelestia/fastfetch" <<<"$t_pixel"; then
    ok "terminal: --pixel wears the pixel greeting over main's prompt"
else
    bad "terminal: --pixel did not resolve _pixel fastfetch + main starship: $t_pixel"
fi
if t_apply --use pixel && [ -e "$t_state/prefer-pixel" ] && [ ! -e "$t_state/prefer-alt" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_state/render/pixel/caelestia/fastfetch" ] &&
    t_apply --use alt-v2 && [ ! -e "$t_state/prefer-pixel" ] &&
    [ "$(readlink -f "$t_home/.config/fastfetch")" = "$t_state/render/main/caelestia/fastfetch" ]; then
    ok "terminal: --use pixel persists and the --alt-v2 alias supersedes it"
else
    bad "terminal: --use pixel did not persist or the --alt-v2 alias did not reset it"
fi
t_apply --use pixel
t_main_oneshot=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" --dry-run --alt-v2 caelestia 2>&1)
if grep -q "render/main/caelestia/starship.toml" <<<"$t_main_oneshot" &&
    ! grep -q "render/pixel/" <<<"$t_main_oneshot"; then
    ok "terminal: a one-shot --alt-v2 (main) wins over a standing pixel choice"
else
    bad "terminal: --alt-v2 lost to the standing pixel choice: $t_main_oneshot"
fi
t_apply --use main
t_fallback="$fixture_home/term-fallback"
mkdir -p "$t_fallback/xenon"
cp "$REPO_DIR/dotfiles/terminal/xenon/starship.toml" "$t_fallback/xenon/"
cp -r "$REPO_DIR/dotfiles/terminal/xenon/fastfetch" "$t_fallback/xenon/"
t_fallback_src=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" TERMINAL_DOTFILES_DIR="$t_fallback" TERMINAL_PREFER_PIXEL=1 bash -c '
    . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh"; . "'"$REPO_DIR"'/scripts/lib/palette.sh"; . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh"
    terminal_source starship xenon')
if [ "$t_fallback_src" = "$t_fallback/xenon/starship.toml" ]; then
    ok "terminal: pixel's prompt inherits main when a shell has no pixel template"
else
    bad "terminal: pixel fallback resolved '$t_fallback_src'"
fi
# doctor must name the selected variant, not hardcode main: terminal_target
# resolves through the saved/one-shot channel, so a worn pixel link is pixel's.
# Extract the read-only check rather than running doctor's live-system checks.
t_doctor_fn=$(mktemp /tmp/smoke-doctor-fn.XXXXXX)
sed -n '/^check_terminal_theme()/,/^}/p' "$REPO_DIR/scripts/doctor.sh" >"$t_doctor_fn"
t_doctor_state="$fixture_home/doctor-state"
mkdir -p "$t_doctor_state"
: >"$t_doctor_state/prefer-pixel"
printf 'xenon\n' >"$t_home/.config/hypr/shells/active.conf"
HOME="$t_home" TERMINAL_STATE_DIR="$t_doctor_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" xenon >/dev/null 2>&1
t_doctor_check() {
    HOME="$t_home" TERMINAL_STATE_DIR="$t_doctor_state" bash -c '
        . "'"$REPO_DIR"'/scripts/lib/shell-common.sh" || exit 1
        . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh" || exit 1
        . "'"$REPO_DIR"'/scripts/lib/palette.sh" || exit 1
        . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh" || exit 1
        ok() { printf "ok    %s\n" "$1"; }
        warn() { printf "WARN  %s\n" "$1"; }
        . "'"$t_doctor_fn"'" || exit 1
        check_terminal_theme
    ' 2>&1
}
t_doctor_saved=$(t_doctor_check)
# The ambient leg must prove the env alias on its own; a saved prefer-pixel
# would select pixel in both legs and hide a broken alias path.
rm -f "$t_doctor_state"/prefer-*
t_doctor_ambient=$(TERMINAL_PREFER_ALT_V3=1 t_doctor_check)
rm -f "$t_doctor_fn"
if grep -q 'fastfetch follows xenon (pixel, --pixel)' <<<"$t_doctor_saved" &&
    grep -q 'fastfetch follows xenon (pixel, --pixel)' <<<"$t_doctor_ambient" &&
    ! grep -q 'fastfetch follows xenon (main' <<<"$t_doctor_saved"; then
    ok "doctor: saved and aliased one-shot pixel selections are reported by canonical id"
else
    bad "doctor: non-main selection mislabeled: saved='$t_doctor_saved' ambient='$t_doctor_ambient'"
fi
t_bad_dir="$fixture_home/term-bad"
mkdir -p "$t_bad_dir/xenon"
printf 'format = "{{nosuchkey}}"\n' >"$t_bad_dir/xenon/starship.toml"
if HOME="$t_home" TERMINAL_STATE_DIR="$fixture_home/term-bad-state" TERMINAL_DOTFILES_DIR="$t_bad_dir" bash -c '
    . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh"; . "'"$REPO_DIR"'/scripts/lib/palette.sh"; . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh"
    ! terminal_render xenon "$TERMINAL_DOTFILES_DIR/xenon/starship.toml" 2>/dev/null &&
    [ ! -e "$TERMINAL_RENDER_DIR/main/xenon/starship.toml" ]'; then
    ok "terminal: an unknown palette token fails the render and ships nothing"
else
    bad "terminal: unknown palette token was rendered"
fi
if grep -q 'terminal_theme_apply "\$SHELL_NAME"' "$REPO_DIR/scripts/switch-shell.sh"; then
    ok "terminal: switch-shell.sh applies the terminal theme"
else
    bad "terminal: switch-shell.sh terminal hook missing"
fi
# The preview is read-only: same live link before and after, temp state only.
t_preview_before=$(readlink -f "$t_home/.config/starship.toml" 2>/dev/null || true)
if HOME="$t_home" "$REPO_DIR/scripts/preview-terminal-themes.sh" --variant alt-v2 xenon >/dev/null 2>&1 &&
    [ "$(readlink -f "$t_home/.config/starship.toml" 2>/dev/null || true)" = "$t_preview_before" ]; then
    ok "terminal: preview renders a shell without retargeting the live links"
else
    bad "terminal: preview-terminal-themes.sh failed or moved a live link"
fi
# The transit prompt's station command over deep, spaced, unicode, root and
# HOME-edge paths. It runs the command through sh and awk, so starship is not needed.
if t_stations=$(bash "$REPO_DIR/tests/terminal-art/test_transit_stations.sh" 2>&1); then
    ok "terminal: transit stations render every path shape"
else
    bad "terminal: $t_stations"
fi

# ── terminal: the shell-independent _themes layer ────────────────────────────
t_lib() { # <body>: run a snippet with the terminal libraries sourced, fixture home and state
    HOME="$t_home" TERMINAL_STATE_DIR="$t_state" bash -c '
        . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh" && . "'"$REPO_DIR"'/scripts/lib/palette.sh" &&
        . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh" || exit 1
        '"$1"
}
t_link() { readlink -f "$t_home/.config/$1" 2>/dev/null || true; }
t_apply_rc() { HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" "$@" >/dev/null 2>&1; echo $?; }
t_theme_list=$(t_lib 'terminal_themes' 2>/dev/null || true)
t_theme_gaps=""
for t_name in $t_theme_list; do
    [ -f "$REPO_DIR/dotfiles/terminal/_themes/$t_name/starship.toml" ] &&
        [ -f "$REPO_DIR/dotfiles/terminal/_themes/$t_name/fastfetch/config.jsonc" ] || t_theme_gaps="$t_theme_gaps $t_name"
done
if [ -n "$t_theme_list" ] && [ -z "$t_theme_gaps" ] &&
    [ "$(find "$REPO_DIR/dotfiles/terminal/_themes" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq "$(wc -w <<<"$t_theme_list")" ]; then
    ok "theme: every _themes theme has a starship and fastfetch template"
else
    bad "theme: _themes incomplete or empty (listed: ${t_theme_list:-none}; gaps:${t_theme_gaps:- none})"
fi
t_apply xenon
if t_apply --theme transit xenon &&
    [ "$(t_link starship.toml)" = "$t_state/render/theme/transit/starship.toml" ] &&
    [ "$(t_link fastfetch)" = "$t_state/render/theme/transit/fastfetch" ] &&
    t_apply xenon &&
    [ "$(t_link starship.toml)" = "$t_state/render/main/xenon/starship.toml" ] &&
    [ "$(t_link fastfetch)" = "$t_state/render/main/xenon/fastfetch" ]; then
    ok "theme: --theme is one switch"
else
    bad "theme: --theme did not link the theme or did not return to main"
fi
if t_apply --use pixel && [ -e "$t_state/prefer-pixel" ] &&
    t_apply --use theme:transit && [ "$(cat "$t_state/theme")" = transit ] &&
    [ ! -e "$t_state/prefer-alt" ] && [ ! -e "$t_state/prefer-pixel" ] &&
    [ "$(t_link starship.toml)" = "$t_state/render/theme/transit/starship.toml" ] &&
    t_apply noctalia &&
    [ "$(t_link starship.toml)" = "$t_state/render/theme/transit/starship.toml" ] &&
    [ "$(t_link fastfetch)" = "$t_state/render/theme/transit/fastfetch" ] &&
    t_apply --use alt-v2 && [ ! -e "$t_state/theme" ]; then
    ok "theme: --use theme:transit persists across shells and clears variant choices"
else
    bad "theme: --use theme:transit did not persist, clear the variant choices, or yield to --use alt-v2"
fi
t_apply --use main
t_apply xenon
t_apply --use theme:transit
t_theme_oneshot=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" --dry-run --pixel xenon 2>&1)
if grep -q "render/main/xenon/starship.toml" <<<"$t_theme_oneshot" &&
    grep -q "render/pixel/xenon/fastfetch" <<<"$t_theme_oneshot" &&
    ! grep -q "render/theme/" <<<"$t_theme_oneshot"; then
    ok "theme: a one-shot --pixel beats a saved theme"
else
    bad "theme: a saved theme beat the one-shot --pixel: $t_theme_oneshot"
fi
t_apply --use main
t_apply xenon
t_before_s=$(t_link starship.toml)
t_before_f=$(t_link fastfetch)
if [ "$(t_apply_rc --theme nope xenon)" = 2 ] && [ "$(t_apply_rc --use theme:nope)" = 2 ] &&
    [ "$(t_apply_rc --theme)" = 2 ] && [ ! -e "$t_state/theme" ] &&
    [ "$(t_link starship.toml)" = "$t_before_s" ] && [ "$(t_link fastfetch)" = "$t_before_f" ]; then
    ok "theme: unknown theme is a usage error"
else
    bad "theme: an unknown theme was not rejected with exit 2 and no change"
fi
printf 'ghost\n' >"$t_state/theme"
t_ghost_err=$(HOME="$t_home" TERMINAL_STATE_DIR="$t_state" "$REPO_DIR/scripts/apply-terminal-theme.sh" xenon 2>&1 >/dev/null) && t_ghost_rc=0 || t_ghost_rc=$?
if [ "$t_ghost_rc" = 0 ] && grep -q "saved theme 'ghost' no longer exists" <<<"$t_ghost_err" &&
    [ "$(grep -c "no longer exists" <<<"$t_ghost_err")" = 1 ] &&
    [ "$(t_link starship.toml)" = "$t_state/render/main/xenon/starship.toml" ]; then
    ok "theme: saved theme that no longer exists falls through"
else
    bad "theme: a vanished saved theme broke the apply (rc=$t_ghost_rc): $t_ghost_err"
fi
rm -f "$t_state/theme"
# --refresh paints with the running shell's palette, so the running shell must be the one xenon_palette recolours.
printf 'xenon\n' >"$t_home/.config/hypr/shells/active.conf"
t_apply --use theme:transit
t_sig_before=$(cat "$t_state/render/theme/transit/starship.toml.sig" 2>/dev/null || true)
xenon_palette "#3344cc"
if [ -n "$t_sig_before" ] && t_apply --refresh &&
    [ "$(t_link starship.toml)" = "$t_state/render/theme/transit/starship.toml" ] &&
    [ -n "$(cat "$t_state/render/theme/transit/starship.toml.sig" 2>/dev/null)" ] &&
    [ "$(cat "$t_state/render/theme/transit/starship.toml.sig")" != "$t_sig_before" ]; then
    ok "theme: --refresh follows a theme link with the running shell's palette"
else
    bad "theme: --refresh did not re-render the worn theme"
fi
t_apply --use upstream
t_probe="$fixture_home/term-probe"
mkdir -p "$t_probe/_themes/probe/fastfetch"
printf '{{live}}\n' >"$t_probe/_themes/probe/fastfetch/live-art"
if HOME="$t_home" TERMINAL_STATE_DIR="$t_state" TERMINAL_DOTFILES_DIR="$t_probe" bash -c '
    . "'"$REPO_DIR"'/scripts/lib/wallpaper.sh"; . "'"$REPO_DIR"'/scripts/lib/palette.sh"; . "'"$REPO_DIR"'/scripts/lib/terminal-theme.sh"
    terminal_render xenon "$TERMINAL_THEMES_DIR/probe/fastfetch" &&
    [ "$(cat "$TERMINAL_RENDER_DIR/theme/probe/fastfetch/live-art")" = "$TERMINAL_STATE_DIR/live/probe" ]'; then
    ok "theme: {{live}} renders to the theme's live dir"
else
    bad "theme: {{live}} did not render to <state>/live/<theme>"
fi
t_preview_before=$(t_link starship.toml)
if HOME="$t_home" "$REPO_DIR/scripts/preview-terminal-themes.sh" --variant theme:transit xenon >/dev/null 2>&1 &&
    [ "$(t_link starship.toml)" = "$t_preview_before" ] &&
    ! HOME="$t_home" "$REPO_DIR/scripts/preview-terminal-themes.sh" --variant theme:nope xenon >/dev/null 2>&1; then
    ok "theme: preview renders a theme without retargeting live links"
else
    bad "theme: preview --variant theme:<name> failed, moved a live link, or accepted an unknown theme"
fi

# ── terminal-art: the live-art painter ───────────────────────────────────────
# paint.py's policy, lock, generations and log are unit-tested with fake theme
# modules. Here, end to end: paint-terminal-art.sh resolves live-art -> theme ->
# live dir -> the palette the greeting was rendered with, against a fixture art
# dir (the real paint.py + artlib.py beside a probe theme, via TERMINAL_ART_DIR);
# its no-op and usage paths; and fish_greeting's still-then-next flow.
if python3 -c 'import PIL' >/dev/null 2>&1; then
    if t_unit=$(cd "$REPO_DIR" && PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=scripts/terminal-art \
        python3 -m unittest discover -s tests/terminal-art -p 'test_*.py' 2>&1); then
        ok "terminal-art: python unit tests pass"
    else
        bad "terminal-art: python unit tests failed: $(tail -n 8 <<<"$t_unit" | tr '\n' ' ')"
    fi
else
    ok "terminal-art: python unit tests pass (skipped: python3/Pillow missing)"
fi

t_art_home="$fixture_home/art-home"
t_art_state="$fixture_home/art-state"
t_art_dir="$fixture_home/art"
t_art_dot="$fixture_home/art-dotfiles"
t_art_live="$t_art_state/live/probe"
mkdir -p "$t_art_home/.config/fastfetch" "$t_art_home/.config/hypr/shells" "$t_art_dir/themes" \
    "$t_art_dot/_themes/probe/fastfetch" "$t_art_home/.config/dcli/scripts"
printf 'xenon\n' >"$t_art_home/.config/hypr/shells/active.conf"
t_paint() { # <args>: the painter against the fixture home, state and art dir; prints its exit code
    HOME="$t_art_home" TERMINAL_STATE_DIR="$t_art_state" TERMINAL_DOTFILES_DIR="$t_art_dot" \
        TERMINAL_ART_DIR="$t_art_dir" "$REPO_DIR/scripts/paint-terminal-art.sh" "$@" >/dev/null 2>&1
    echo $?
}
t_tree() { find "$t_art_home" "$t_art_state" 2>/dev/null | sort; }
t_tree_before=$(t_tree)
# transit is a real theme that draws no live art (no themes/transit.py in the repo's art dir).
t_transit_rc=$(HOME="$t_art_home" TERMINAL_STATE_DIR="$t_art_state" \
    "$REPO_DIR/scripts/paint-terminal-art.sh" --still --theme transit >/dev/null 2>&1; echo $?)
if [ "$(t_paint --still)" = 0 ] && [ "$(t_paint --next)" = 0 ] && [ "$t_transit_rc" = 0 ] &&
    [ ! -e "$t_art_state" ] && [ "$(t_tree)" = "$t_tree_before" ]; then
    ok "terminal-art: painter is a no-op without a live theme"
else
    bad "terminal-art: painter without a live theme failed or created files"
fi
if [ "$(t_paint)" = 2 ] && [ "$(t_paint --still --next)" = 2 ] && [ "$(t_paint --still --theme)" = 2 ] &&
    [ "$(t_paint --next --theme nope)" = 2 ] && [ "$(t_paint --sometimes)" = 2 ] && [ ! -e "$t_art_state" ]; then
    ok "terminal-art: painter usage errors exit 2 and change nothing"
else
    bad "terminal-art: painter accepted a bad command line"
fi

cp "$REPO_DIR/scripts/terminal-art/paint.py" "$REPO_DIR/scripts/terminal-art/artlib.py" "$t_art_dir/"
cat >"$t_art_dir/themes/probe.py" <<'PY'
"""Smoke-test theme: a stand-in logo; refuses to paint a red primary."""

from artlib import PaintContext, Painted

REPAINT_AFTER_GREETING = False
LIFETIME_S = 600


def paint(ctx: PaintContext) -> Painted:
    if ctx.palette.primary == (255, 0, 0):
        raise RuntimeError("probe refuses red")
    (ctx.out_dir / "logo.png").write_bytes(b"\x89PNG probe")
    return Painted(expires=int(ctx.now.timestamp()) + LIFETIME_S)
PY
printf 'format = "probe "\n' >"$t_art_dot/_themes/probe/starship.toml"
printf '{"logo": {"type": "none"}, "modules": []}\n' >"$t_art_dot/_themes/probe/fastfetch/config.jsonc"
printf '{{live}}\n' >"$t_art_dot/_themes/probe/fastfetch/live-art"
art_palette() { xenon_palette "$1" "$t_art_home"; }
t_art_apply() {
    HOME="$t_art_home" TERMINAL_STATE_DIR="$t_art_state" TERMINAL_DOTFILES_DIR="$t_art_dot" \
        "$REPO_DIR/scripts/apply-terminal-theme.sh" "$@" >/dev/null 2>&1
}
t_art_rendered="$t_art_state/render/theme/probe/fastfetch"
art_palette "#12ab34"
t_art_apply --theme probe xenon
# The shell recolours after the render: the art must still match the greeting it sits in.
art_palette "#ff0000"
if [ "$(readlink -f "$t_art_home/.config/fastfetch")" = "$t_art_rendered" ] &&
    [ "$(cat "$t_art_rendered/live-art")" = "$t_art_live" ] &&
    grep -q '"primary":"#12ab34"' "$t_art_rendered.palette" &&
    [ "$(t_paint --still)" = 0 ] && [ -L "$t_art_live" ] && [ "$(cat "$t_art_live/kind")" = still ] &&
    grep -q '"primary":"#12ab34"' "$t_art_live/palette" &&
    [ "$(t_paint --next)" = 0 ] && [ "$(cat "$t_art_live/kind")" = full ]; then
    ok "terminal-art: painter paints the worn theme in the palette its greeting was rendered with"
else
    bad "terminal-art: painter did not paint the worn theme with the recorded palette"
fi
t_art_before=$(readlink "$t_art_live" 2>/dev/null || true)
t_art_apply --refresh
if grep -q '"primary":"#ff0000"' "$t_art_rendered.palette" && [ "$(t_paint --next)" = 1 ] &&
    [ "$(readlink "$t_art_live")" = "$t_art_before" ] && [ -f "$t_art_live/logo.png" ] &&
    grep -q "probe next failed: RuntimeError: probe refuses red" "$t_art_state/live/paint.log" &&
    [ -z "$(find "$t_art_state/live" -name '*.tmp')" ]; then
    ok "terminal-art: a failed paint exits 1, keeps the old art and logs why"
else
    bad "terminal-art: a failed paint lost the old art, left debris, or was not logged"
fi
rm -f "$t_art_rendered.palette"
art_palette "#0000ff"
if [ "$(t_paint --next)" = 0 ] && grep -q '"primary":"#0000ff"' "$t_art_live/palette"; then
    ok "terminal-art: painter falls back to the running shell's palette when no render recorded one"
else
    bad "terminal-art: painter did not fall back to the running shell's palette"
fi
# The preview paints each shell's still in that shell's palette: glyph's is fine, xenon's red one is refused.
t_preview_art() { # <shell>: preview the probe theme; prints stderr, returns its status
    {
        HOME="$t_art_home" TERMINAL_DOTFILES_DIR="$t_art_dot" TERMINAL_ART_DIR="$t_art_dir" \
            "$REPO_DIR/scripts/preview-terminal-themes.sh" --variant theme:probe "$1" >/dev/null
    } 2>&1
}
art_palette "#ff0000"
if t_preview_art glyph >/dev/null && ! t_preview_red=$(t_preview_art xenon) &&
    grep -q "live art failed to paint for xenon" <<<"$t_preview_red"; then
    ok "theme: preview paints a live-art theme's still in each shell's palette"
else
    bad "theme: preview did not paint live art per shell: ${t_preview_red:-}"
fi
art_palette "#0000ff"
if command -v fish >/dev/null 2>&1; then
    if fish -n "$REPO_DIR/dotfiles/fish/functions/fish_greeting.fish" 2>/dev/null; then
        ok "terminal-art: fish_greeting parses"
    else
        bad "terminal-art: fish -n rejects fish_greeting.fish"
    fi
    # Only the painter is reachable from the fixture's ~/.config/dcli, so no refresher runs.
    ln -sfn "$REPO_DIR/scripts/paint-terminal-art.sh" "$t_art_home/.config/dcli/scripts/paint-terminal-art.sh"
    rm -rf "$t_art_state/live"
    HOME="$t_art_home" TERMINAL_STATE_DIR="$t_art_state" TERMINAL_ART_DIR="$t_art_dir" fish --no-config -c \
        "source '$REPO_DIR/dotfiles/fish/functions/fish_greeting.fish'; fish_greeting" >/dev/null 2>&1
    t_art_still=$(cat "$t_art_live/kind" 2>/dev/null || true)
    T_ART_POLL_ITERS=50
    T_ART_POLL_S=0.1
    for _ in $(seq "$T_ART_POLL_ITERS"); do
        [ "$(cat "$t_art_live/kind" 2>/dev/null)" = full ] && break
        sleep "$T_ART_POLL_S"
    done
    if [ -n "$t_art_still" ] && [ "$(cat "$t_art_live/kind" 2>/dev/null)" = full ]; then
        ok "terminal-art: fish_greeting paints a still before fastfetch and the full art after it"
    else
        bad "terminal-art: fish_greeting did not paint (still before: '${t_art_still}', after: '$(cat "$t_art_live/kind" 2>/dev/null)')"
    fi
else
    ok "terminal-art: fish_greeting parses (skipped: fish missing)"
fi

# horizon: the real painter and the real theme, end to end in a fixture home.
if python3 -c 'import PIL' >/dev/null 2>&1; then
    t_hz_home="$fixture_home/horizon-home"
    t_hz_state="$fixture_home/horizon-state"
    mkdir -p "$t_hz_home/.config/hypr/shells"
    printf 'xenon\n' >"$t_hz_home/.config/hypr/shells/active.conf"
    art_palette "#12ab34" "$t_hz_home"
    t_hz() { HOME="$t_hz_home" TERMINAL_STATE_DIR="$t_hz_state" "$@" >/dev/null 2>&1; }
    t_hz "$REPO_DIR/scripts/apply-terminal-theme.sh" --use theme:horizon xenon
    t_hz_live="$t_hz_state/live/horizon"
    if t_hz "$REPO_DIR/scripts/paint-terminal-art.sh" --still && [ "$(cat "$t_hz_live/kind" 2>/dev/null)" = still ] &&
        t_hz "$REPO_DIR/scripts/paint-terminal-art.sh" --next && [ -L "$t_hz_live" ] && [ -e "$t_hz_live/logo.png" ] &&
        [ "$(cat "$t_hz_live/kind")" = full ] && [ "$(wc -w <"$t_hz_live/sun")" = 3 ] &&
        python3 -c 'import sys; from PIL import Image; im = Image.open(sys.argv[1]); sys.exit(0 if getattr(im, "n_frames", 1) > 1 else 1)' "$t_hz_live/logo.png"; then
        ok "terminal-art: horizon paints a still and a full sky"
    else
        bad "terminal-art: horizon did not paint a still and an animated full sky"
    fi
else
    ok "terminal-art: horizon paints a still and a full sky (skipped: Pillow missing)"
fi

# ── verdict ──────────────────────────────────────────────────────────────────
if [ "$failures" -eq 0 ]; then
    printf 'smoke: all checks passed\n'
    exit 0
fi
printf 'smoke: %s failure(s)\n' "$failures"
exit 1
