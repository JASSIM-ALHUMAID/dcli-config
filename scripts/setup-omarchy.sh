#!/bin/bash
# Bootstrap the omarchy shell — basecamp/omarchy, branch "quattro" (v4.0.0.alpha).
#
# WHAT THIS IS NOT: omarchy ships a whole-distro installer (install.sh). We never
# run it. It sets up sddm, plymouth, snapper snapshots, ufw, docker, PAM lockout
# limits and a chromium policy dir under /etc and /usr, and its config/ tree
# overwrites ~/.config for alacritty, foot, ghostty, btop, git, tmux, lazygit and
# nvim — all of which are dcli-symlinked here. This script reproduces by hand the
# only two user-level steps that matter: the checkout, and the theme seed from
# install/user/theme.sh.
#
# v4 is a good fit for this repo because it dropped waybar/walker: the whole
# desktop is now ONE quickshell instance, started as
#   quickshell -n -p $OMARCHY_PATH/shell
# and its Hyprland config is Lua. The v3 line (branch master) is .conf +
# waybar + walker + mako + swaybg and does not fit an all-Lua setup.
#
# CRITICAL: we do NOT install quickshell-git here even though it is in omarchy's
# package list. The quickshell provider is owned declaratively by
# modules/shells-quickshell{,-git}.yaml and must have exactly one owner — see
# docs/PACKAGE-CONFLICTS.md. omarchy runs on whichever provider is enabled.
#
# Layout this script produces:
#   ~/.local/share/omarchy          — the checkout; this is $OMARCHY_PATH
#     └ shell/                      — the quickshell shell (shell.qml + plugins/)
#     └ bin/                        — ~150 omarchy-* scripts, must be on PATH
#     └ default/hypr/*.lua          — Hyprland defaults, entered via bootstrap.lua
#   ~/.config/omarchy               — user config; linked to dcli by link-dotfiles.sh
#   ~/.local/state/omarchy          — generated state (current theme, toggles,
#                                     done markers). Machine-local, never in git.
#
# $OMARCHY_PATH defaults to /usr/share/omarchy upstream, and nothing in this repo
# puts it in the session environment on purpose — see docs/shells/omarchy.md for
# why that was a mistake the one time it was tried. This script exports it inline
# for the omarchy-* commands it runs; the Hyprland config resolves it itself.
#
# Safe to re-run: it never clones over an existing setup and never re-seeds a
# theme that is already set.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=lib/hook-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/hook-common.sh" || exit 1
# shell-common derives every path from HOME, and dcli hooks may run as root.
HOME="$REAL_HOME"
export HOME
# shellcheck source=lib/shell-common.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell-common.sh" || exit 1

REPO_URL="https://github.com/basecamp/omarchy.git"
REPO_BRANCH="quattro"
OMARCHY_PATH="$REAL_HOME/.local/share/omarchy"
STATE_DIR="$REAL_HOME/.local/state/omarchy"
CONF_DIR="$REAL_HOME/.config/omarchy"

# omarchy-* scripts call each other by bare name and read $OMARCHY_PATH.
as_omarchy() {
    as_user env OMARCHY_PATH="$OMARCHY_PATH" PATH="$OMARCHY_PATH/bin:$PATH" "$@"
}

# 1) Clone upstream on the quattro branch. No submodules — the repo has none.
#    Unlike the other shells there is no personal fork: 4.0 is alpha and moves
#    daily, so we track upstream and fast-forward with update-omarchy.sh.
clone_checkout "$OMARCHY_PATH" "$REPO_URL" "$REPO_BRANCH" "omarchy"

# 2) Runtime dependencies are declared in modules/shell-omarchy.yaml, not
#    installed here: hooks are `once`, but module packages are re-checked on
#    every sync. The omarchy packages deliberately left out of that list:
#
#   provider/system : quickshell-git hyprland uwsm sddm plymouth kernel-modules-hook
#   apps            : chromium obsidian libreoffice-fresh nautilus evince
#                     kdenlive obs-studio pinta moonlight-qt gnome-calculator
#                     gnome-disk-utility localsend xournalpp
#   toolchains      : docker* ruby rust mise luarocks dotnet-runtime
#                     postgresql-libs mariadb-libs tree-sitter-cli
#   omarchy's own repo (pkgs.omarchy.org, NOT on the AUR — these back the
#   `omarchy-menu` extras, not the shell itself):
#                     aether omacut omawrite cliamp tobi-try omarchy-nvim
#
# If something in that last group turns out to be load-bearing for the bar,
# record it in docs/shells/omarchy.md rather than quietly adding it there.

# 3) State and user-config directories. ~/.config/omarchy itself is created and
#    linked into this repo by link-dotfiles.sh; only make its themes/ subdir,
#    which omarchy-theme-set expects to exist for user-supplied themes.
as_user mkdir -p "$STATE_DIR" "$STATE_DIR/toggles" "$STATE_DIR/done" "$CONF_DIR/themes"

# 4) Fence off the parts of omarchy's theming that reach outside its own dirs.
#    `omarchy-theme-set` fans out to editors on every theme change; these flag
#    files are omarchy's own opt-out (bin/omarchy-toggle-enabled), so we set
#    them rather than patching the checkout — patches would block a ff pull.
#    Neovim is this machine's default editor (hosts/all-shells.yaml default_apps).
for t in skip-vscode-theme-changes skip-vscode-insiders-theme-changes \
         skip-codium-theme-changes skip-cursor-theme-changes; do
    as_user touch "$STATE_DIR/toggles/$t"
done

# 5) Skip omarchy's first-run sequence. It is fired from omarchy's own
#    autostart.lua on every session start, and on a machine we did not install
#    with install.sh most of it is wrong or unwanted:
#      - installs pacman post-update hooks (voxtype, fingerprint)
#      - `systemctl --user enable --now` five units that only exist when the
#        omarchy package installed them (bt-agent, omarchy-sleep-lock, …)
#      - gsettings the GTK/icon theme for the whole user session, i.e. for the
#        other six shells too
#      - audio "speaker tuning" aimed at specific laptop hardware
#    Marking it done is omarchy's own mechanism (bin/omarchy-done), so nothing
#    is patched. Run `omarchy-first-run --force` by hand if you ever want it.
as_user touch "$STATE_DIR/done/first-run-user"

# 5a) Theme stills, intros and loops live in three external repos, not in this
#     checkout. Fetch them into the user-local packaged-themes prefix before
#     seeding the theme so the first staging already includes them.
bash "$(dirname "$(readlink -f "$0")")/update-omarchy-assets.sh" || exit 1

# 6) Seed the theme, mirroring install/user/theme.sh. The shell needs
#    ~/.local/state/omarchy/current/theme to exist: omarchy's Hyprland config
#    require()s omarchy.current.theme.hyprland from there, and the bar reads its
#    colours from the same place. Guarded, so a re-run never overrides the theme
#    you switched to.
if [ -s "$STATE_DIR/current/theme.name" ]; then
    echo ":: omarchy theme already set ($(cat "$STATE_DIR/current/theme.name"))"
else
    echo ":: Seeding omarchy theme: Tokyo Night"
    as_omarchy omarchy-theme-set "Tokyo Night"
fi

# 7) Register omarchy's icon font. The bar's menu button (and other shell
#    glyphs) render codepoints from the "omarchy" font family, which the real
#    install ships as a system package. From a checkout, fontconfig never sees
#    it and the bar's top-left icon renders as a tofu box. A symlink keeps it
#    current across checkout updates.
as_user mkdir -p "$REAL_HOME/.local/share/fonts"
as_user ln -sf "$OMARCHY_PATH/default/fonts/omarchy/omarchy.ttf" "$REAL_HOME/.local/share/fonts/omarchy.ttf"
as_user fc-cache -f "$REAL_HOME/.local/share/fonts" >/dev/null 2>&1 || true

# 8) Lock-screen PAM. The shell REFUSES to lock (logs "lock-denied:
#    missing-pam") unless /etc/pam.d/omarchy-lock-password exists — upstream's
#    installer writes it via bin/omarchy-apply-lock (sudo). Not done here so
#    this script stays root-free; run it once by hand:
#      sudo env PATH="$OMARCHY_PATH/bin:\$PATH" "$OMARCHY_PATH/bin/omarchy-apply-lock"

# 9) Seed the internal-monitor scale state. omarchy's clamshell/wake logic
#    (bin/omarchy-hyprland-monitor-clamshell, run by omarchy-system-wake after
#    every idle wake — i.e. right after unlocking) resolves the laptop panel's
#    scale from ~/.config/hypr/monitors.lua — a file this repo must never
#    create (see trap 1 in shells/omarchy/hyprland.lua) — then from this state
#    file, then falls back to a hard-coded scale of 2. Unseeded, the first
#    unlock rescales the desktop. Seed it with the live scale (or 1) once;
#    the script maintains it itself afterwards.
SCALE_STATE="$STATE_DIR/toggles/hypr/internal-monitor-scale"
if [ ! -f "$SCALE_STATE" ]; then
    as_user mkdir -p "$STATE_DIR/toggles/hypr"
    live_scale=$(hyprctl monitors -j 2>/dev/null | jq -r '.[] | select(.name | startswith("eDP")) | .scale' 2>/dev/null | head -1)
    case "$live_scale" in
        ''|null) live_scale=1 ;;
    esac
    as_user sh -c "echo '$live_scale' > '$SCALE_STATE'"
    echo ":: Seeded internal-monitor scale state: $live_scale"
fi

# 10) Video wallpaper engine. The login intro and wallpaper crossfade are
#     driven by `owe`, a separate binary listed in omarchy's base packages but
#     absent from a checkout-only setup — without it the shell still shows the
#     still and every intro script fails soft. Build upstream into ~/.local:
#     no sudo, no /etc/pacman.conf edit, and the installer enables the
#     owed.service user unit itself. update-omarchy.sh rebuilds it thereafter.
OWE_DIR="$REAL_HOME/.local/src/owe"
clone_checkout "$OWE_DIR" "https://github.com/omacom/owe.git" main owe || exit 1
# as_user_session, not as_user: the installer calls systemctl --user, and a hook
# has no session bus of its own (see the helper's comment in hook-common.sh).
as_user_session bash "$OWE_DIR/packaging/install.sh" || exit 1
# Its installer enables AND starts owed.service for the whole session, which
# would draw over other shells. switch-shell.sh starts/stops it with the omarchy
# shell; disable alone drops the autostart link but leaves the daemon painting,
# so stop the installer's copy too unless omarchy is the live shell.
as_user_session systemctl --user disable owed.service || exit 1
if [ "$(current_shell)" != omarchy ]; then
    as_user_session systemctl --user stop owed.service || exit 1
fi

echo ":: omarchy ready — switch with switch-shell.sh omarchy"
echo "   (no relogin needed: the Hyprland config resolves OMARCHY_PATH itself,"
echo "    and omarchy's own envs.lua puts its bin/ on PATH for the session)"
