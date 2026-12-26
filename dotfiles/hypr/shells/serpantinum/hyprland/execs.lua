-- serpantinumd keeps a pid + lock file, so starting it here and from
-- switch-shell.sh is safe (the second start exits).
hl.on("hyprland.start", function()
    hl.exec_cmd(os.getenv("HOME") .. "/.local/share/serpantinum/bin/serpantinumd start")
end)
