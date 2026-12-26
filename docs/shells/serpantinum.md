# serpantinum

[ilyamiro/serpantinum](https://github.com/ilyamiro/serpantinum) — a Quickshell
desktop for Hyprland (also Niri, Sway, Mango, Umbriel) that ships as a full
desktop: its own bar, dock, notifications, lock screen, settings app, SDDM
theme and a self-updater. AGPL-3.0.

## How it is supplied

A **checkout** at `~/.local/share/serpantinum` (branch `master`), cloned by
`scripts/setup-serpantinum.sh`. Upstream's `curl | bash` installer is **never
run**: it rewrites `~/.config/hypr`, copies kitty/cava/fastfetch configs and
sets up SDDM and system services, all of which dcli owns here.

Runtime dependencies come from upstream's AUR PKGBUILD
(`packaging/aur/serpantinum`) and are declared in `modules/shell-serpantinum.yaml`:
the module owns them, never a hook. `quickshell` is deliberately absent from the
module: the provider has exactly one owner
(`modules/shells-quickshell{,-git}.yaml`), and serpantinum runs on whichever is
enabled. Hyprland is the compositor, not a dependency.

## Running

```bash
scripts/switch-shell.sh serpantinum   # launches serpantinumd from the checkout
serpantinumd status                  # the daemon's own CLI (start|stop|status)
```

`serpantinumd` starts Quickshell with `-p <checkout>/src/quickshell`, so the
running process is matched as `quickshell .*serpantinum/src/quickshell`. The
daemon keeps a pid + lock file, so the hyprland.lua autostart and switch-shell's
launch cannot double-start it. `serpantinumd stop` is a real graceful quit and
switch-shell uses it.

The compositor config is dcli's own
(`dotfiles/hypr/shells/serpantinum/hyprland.lua`); upstream's
`compositors/hyprland/` is never copied into `~/.config/hypr`.

## Its config

- `~/.config/serpantinum/settings.json` — the shell's settings, rewritten at
  runtime. The setup hook seeds it from the checkout's defaults only when it is
  missing; it is not a dcli dotfile (a sync must not replace live settings).
- `~/.local/state/serpantinum/` — generated state: `qs_colors.json` (the live
  matugen palette, read by `scripts/lib/palette.sh`) and the wallpaper cache.
  The chosen wallpaper is the `wallpaper` key in settings.json (read by
  `scripts/lib/wallpaper.sh` for the GRUB/SDDM layers).
- Wallpapers are plain files in the `wallpaperDir` setting; upstream's pack is
  at [shell-wallpapers](https://github.com/ilyamiro/shell-wallpapers).

## Updating

Upstream self-updates: it stages releases under
`~/.local/share/serpantinum` and prompts to restart. `scripts/update-shells.sh`
therefore reports the checkout without pulling it. The dcli-side pieces
(Hyprland config, SDDM/GRUB/terminal layers) update with the repo as usual.

## What dcli keeps instead of upstream's installer

| Layer | Owner |
| --- | --- |
| Hyprland config | `dotfiles/hypr/shells/serpantinum/` |
| Keybinds (incl. `SUPER + SHIFT + O`) | dcli common layer |
| SDDM theme | dcli's renderer (`LOOK_TABLE` row) |
| GRUB theme | dcli's renderer (`WALLPAPER_SOURCES` record) |
| Terminal prompt | `dotfiles/terminal/serpantinum/` (fastfetch from upstream) |
