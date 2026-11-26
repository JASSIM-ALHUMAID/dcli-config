-- ~/.config/hypr/shells/nyx/hyprland.lua
-- nyx — loader for the checkout's (or package's) own Hyprland config.
--
-- nyx ships a complete Hyprland 0.57 Lua config (`hypr/nyx.lua`): base,
-- generated appearance, the user's `~/.config/nyx/hypr/user/*.lua` and the
-- settings app's `gui.lua`. This file only locates that tree, loads it, and
-- adds the one bind every shell here shares (SUPER + SHIFT + O). It does NOT
-- use the dcli `common.*` layer: nyx owns gaps, borders, animations and rules
-- through its theme tokens, and layering house preferences over them would
-- fight the next theme change.
--
-- The same entry is used by `packaging/session/nyx-session`; because it is
-- dofile()d from another config, `nyx.embedded` is true and `base.lua` leaves
-- the shell start to switch-shell.sh (or to that launcher).

local home = os.getenv("HOME")
if not home or home:sub(1, 1) ~= "/" then
	io.stderr:write("shells/nyx/hyprland.lua: HOME is not an absolute path\n")
	return
end

-- Installed package first, checkout second — the same precedence as
-- switch-shell.sh's launch_nyx. A root only counts when a dofile() will work.
local INSTALLED_ROOT = "/usr/share/nyx"
local CHECKOUT_ROOT = home .. "/Projects/nyx"

local function readable(path)
	local file = io.open(path, "r")
	if not file then return false end
	file:close()
	return true
end

local function complete(root)
	return readable(root .. "/shell.qml") and readable(root .. "/hypr/nyx.lua")
end

local function find_root()
	for _, root in ipairs({ INSTALLED_ROOT, CHECKOUT_ROOT }) do
		if complete(root) then return root end
	end
	return nil
end

-- Unbind first: a rebind of a live combo stacks handlers (two binds on one
-- combo both fire). nyx does not use this key, but the previous shell might.
local function switch_bind()
	hl.unbind("SUPER + SHIFT + O")
	hl.bind("SUPER + SHIFT + O", hl.dsp.exec_cmd(home .. "/.config/dcli/scripts/switch-shell.sh"))
end

local root = find_root()
if not root then
	io.stderr:write(
		"shells/nyx/hyprland.lua: nyx not found (looked for "
			.. INSTALLED_ROOT
			.. " and "
			.. CHECKOUT_ROOT
			.. ") — install nyx-shell-git or clone nyx there\n"
	)
	switch_bind()
	return
end

-- A checkout's `nyx.action()` binds run `nyx ipc action ...`, and nothing else
-- puts the checkout's bin on PATH. hl.env() updates Hyprland's own process
-- environment (setenv), so a bind spawned after a live switch finds it without
-- a relogin. The packaged tree installs the command as /usr/bin/nyx-shell,
-- already on PATH, and its patched config calls that name.
if root ~= INSTALLED_ROOT then
	local bin = root .. "/bin"
	local path = os.getenv("PATH") or ""
	if not path:find(bin, 1, true) then
		hl.env("PATH", path == "" and bin or (bin .. ":" .. path))
	end
end

-- Load nyx's four layers. A rejected user/gui layer must not take every bind
-- on the desktop with it: report the error and keep the switcher reachable.
local ok, problem = xpcall(function() dofile(root .. "/hypr/nyx.lua") end, debug.traceback)
if not ok then
	io.stderr:write("shells/nyx/hyprland.lua: nyx config failed:\n" .. tostring(problem) .. "\n")
end

switch_bind()
