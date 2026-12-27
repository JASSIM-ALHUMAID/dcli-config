-- ~/.config/hypr/shells/novae/overrides.lua
-- Applied after novae's Hyprland config (upstream caelestia-dots hyprland.lua).

-- ── Nexus default apps ──
-- Nexus → Apps writes general.apps.* to shell.json only. The upstream keybinds
-- launch the separate vars.terminal/browser/fileExplorer/audioSettings strings
-- from hypr-vars.lua, so a pick there never reached Super+T/W/E or Ctrl+Alt+V.
-- Route those binds through the launcher that reads shell.json at press time
-- (no Hyprland reload needed after a Nexus change). The keybind combos still
-- come from variables, so rebinding a keybind in Nexus is respected.
local vars_ok, vars = pcall(require, "variables")
if not vars_ok or type(vars) ~= "table" then vars = {} end

local launcher = (os.getenv("HOME") or "") .. "/.config/dcli/scripts/launch-novae-app.sh"
local function launch_app(combo, app)
    if type(combo) ~= "string" or combo == "" then return end
    hl.unbind(combo)
    hl.bind(combo, hl.dsp.exec_cmd(launcher .. " " .. app))
end

launch_app(vars.kbTerminal, "terminal")
launch_app(vars.kbBrowser, "browser")
launch_app(vars.kbFileExplorer, "explorer")
launch_app("CTRL + ALT + V", "audio")

-- ── Nexus custom keybinds and gestures ──
-- Nexus writes customBinds/customGestures into hypr-vars.lua, but upstream
-- caelestia's keybinds.lua/gestures.lua never read those tables: the upstream
-- hyprland.lua only merges top-level keys into `variables`. Register them here
-- so what the Keybinds page (and its reload) saves actually reaches Hyprland.
local overrides_ok, overrides = pcall(require, "hypr-vars")
if not overrides_ok or type(overrides) ~= "table" then overrides = {} end

if type(overrides.customBinds) == "table" then
    for _, bind in ipairs(overrides.customBinds) do
        local combo = type(bind) == "table" and bind.combo or nil
        local command = type(bind) == "table" and bind.command or nil
        if type(combo) == "string" and combo ~= "" and type(command) == "string" and command ~= "" then
            hl.unbind(combo)
            hl.bind(combo, hl.dsp.exec_cmd(command))
        end
    end
end

if type(overrides.customGestures) == "table" then
    for _, gesture in ipairs(overrides.customGestures) do
        local fingers = type(gesture) == "table" and tonumber(gesture.fingers) or nil
        local direction = type(gesture) == "table" and gesture.direction or nil
        local command = type(gesture) == "table" and gesture.command or nil
        if fingers and type(direction) == "string" and direction ~= "" and
            type(command) == "string" and command ~= "" then
            hl.gesture({
                fingers = fingers,
                direction = direction,
                action = function() hl.exec_cmd(command) end,
            })
        end
    end
end
