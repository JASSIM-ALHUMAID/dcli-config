-- ~/.config/hypr/shells/serpantinum/hyprland.lua
-- serpantinum (ilyamiro/serpantinum) - Hyprland Lua config (modular loader)
--
-- The shell is a Quickshell desktop launched by its own daemon
-- (~/.local/share/serpantinum/bin/serpantinumd, a checkout). dcli owns this
-- compositor config and the general keybinds: upstream's compositors/hyprland/
-- is never copied into ~/.config/hypr.

-- Upstream's env.lua sets qt6ct for its Qt widgets; dcli's common/env.lua does
-- not (it is shell-specific). Must run before the shell's QML starts.
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")

-- Modules are fully qualified: ~/.config/hypr/hyprland/ is a real directory
-- other shells' upstreams write into, so a bare "hyprland.<name>" could be
-- shadowed there. Preferences shared by every standalone shell are in
-- ~/.config/hypr/common/.
require("common.monitor")

require("common.env")
require("common.general")
require("common.input")
require("common.bind-options")
require("common.gestures")
require("common.scrolling")
require("common.decoration")
require("common.animations")
require("common.workspace-slide")
require("common.misc")
require("common.rules")
-- dofile, not require: `hyprctl reload` re-runs this file, and require()
-- would hand back the first load's cached modules (repo idiom: only
-- hyprmod.lua is require()d, so Hyprland's autoreload tracks it).
local shell_dir = os.getenv("HOME") .. "/.config/hypr/shells/serpantinum"
dofile(shell_dir .. "/hyprland/execs.lua")
dofile(shell_dir .. "/hyprland/keybinds.lua")
