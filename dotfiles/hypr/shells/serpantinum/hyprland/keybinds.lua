-- serpantinum's binds, ported from upstream's compositors/hyprland config.
-- Unlike the other shells' upstreams, serpantinum's CLI is how its UI is driven
-- (`serpantinum msg toggle <panel>`), so these binds ARE the shell's Hyprland
-- integration. dcli spends no common layer on keybinds, so nothing here
-- conflicts; the switcher bind is kept at the bottom.
--
-- Substitutions for a checkout-only setup:
--   terminal    wezterm-gui (the house terminal; kitty is still installed for
--               the shell's own launcher default)
--   fileManager thunar - upstream binds `ski`, which its installer modules
--               install and this repo never runs
--   browser     zen-browser (the house default in the other shells)

local terminal = "wezterm-gui"
local fileManager = "thunar"
local browser = "zen-browser"

-- 3-finger workspace gestures come from dcli's common/gestures.lua.
hl.bind("SUPER + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind("SUPER + mouse:273", hl.dsp.window.resize(), { mouse = true })

hl.bind("SUPER + SHIFT + Left", hl.dsp.window.resize({ x = -50, y = 0, relative = true }), { repeating = true })
hl.bind("SUPER + SHIFT + Right", hl.dsp.window.resize({ x = 50, y = 0, relative = true }), { repeating = true })
hl.bind("SUPER + SHIFT + Up", hl.dsp.window.resize({ x = 0, y = -50, relative = true }), { repeating = true })
hl.bind("SUPER + SHIFT + Down", hl.dsp.window.resize({ x = 0, y = 50, relative = true }), { repeating = true })

hl.bind("SUPER + CTRL + Left", hl.dsp.window.move({ direction = "l" }))
hl.bind("SUPER + CTRL + Right", hl.dsp.window.move({ direction = "r" }))
hl.bind("SUPER + CTRL + Up", hl.dsp.window.move({ direction = "u" }))
hl.bind("SUPER + CTRL + Down", hl.dsp.window.move({ direction = "d" }))

hl.bind("SUPER + Left", hl.dsp.focus({ direction = "left" }))
hl.bind("SUPER + Right", hl.dsp.focus({ direction = "right" }))
hl.bind("SUPER + Up", hl.dsp.focus({ direction = "up" }))
hl.bind("SUPER + Down", hl.dsp.focus({ direction = "down" }))

hl.bind("SUPER + Q", hl.dsp.window.close())
hl.bind("SUPER + ALT + F", hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }))
hl.bind("SUPER + SHIFT + F", hl.dsp.window.float({ action = "toggle" }))

hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("serpantinum brightness lower"), { locked = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("serpantinum brightness raise"), { locked = true })

hl.bind("Print", hl.dsp.exec_cmd("serpantinum screenshot"), { locked = true })
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("serpantinum screenshot --edit"), { locked = true })
hl.bind("SUPER + Print", hl.dsp.exec_cmd("serpantinum screenshot --full"), { locked = true })
hl.bind("SUPER + SHIFT + Print", hl.dsp.exec_cmd("serpantinum screenshot --full --edit"), { locked = true })

hl.bind("XF86PowerOff", hl.dsp.exec_cmd("serpantinum lock"), { locked = true })
hl.bind("SUPER + L", hl.dsp.exec_cmd("serpantinum lock"), { repeating = true, locked = true })

hl.bind("SUPER + SPACE", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("serpantinum volume mic-toggle"), { locked = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("serpantinum volume mute-toggle"), { locked = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("serpantinum volume lower"), { repeating = true, locked = true })
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("serpantinum volume raise"), { repeating = true, locked = true })

hl.bind("SUPER + F", hl.dsp.exec_cmd(browser))
hl.bind("SUPER + E", hl.dsp.exec_cmd(fileManager))
hl.bind("SUPER + RETURN", hl.dsp.exec_cmd(terminal))

hl.bind("SUPER + R", hl.dsp.exec_cmd("serpantinum reload"))
hl.bind("SUPER + C", hl.dsp.exec_cmd("serpantinum msg toggle clipboard"))
hl.bind("SUPER + D", hl.dsp.exec_cmd("serpantinum msg toggle launcher"))
hl.bind("SUPER + M", hl.dsp.exec_cmd("serpantinum msg toggle music"))
hl.bind("SUPER + B", hl.dsp.exec_cmd("serpantinum msg toggle system"))
hl.bind("SUPER + W", hl.dsp.exec_cmd("serpantinum msg toggle wallpaper"))
hl.bind("SUPER + S", hl.dsp.exec_cmd("serpantinum msg toggle calendar"))
hl.bind("SUPER + N", hl.dsp.exec_cmd("serpantinum msg toggle network"))
hl.bind("SUPER + V", hl.dsp.exec_cmd("serpantinum msg toggle volume"))
hl.bind("SUPER + H", hl.dsp.exec_cmd("serpantinum msg toggle settings"))
hl.bind("SUPER + A", hl.dsp.exec_cmd("serpantinum msg bar autohide"))

for i = 1, 10 do
    local ws = tostring(i)
    local key = tostring(i % 10)
    hl.bind("SUPER + " .. key, hl.dsp.exec_cmd("serpantinum msg workspace " .. ws))
    hl.bind("SUPER + SHIFT + " .. key, hl.dsp.exec_cmd("serpantinum msg workspace " .. ws .. " move"))
end

-- The one bind every dcli shell keeps: back to the shell switcher. Last, so it
-- wins over anything above that might claim the combo.
hl.unbind("SUPER + SHIFT + O")
hl.bind("SUPER + SHIFT + O", hl.dsp.exec_cmd(os.getenv("HOME") .. "/.config/dcli/scripts/switch-shell.sh"))
