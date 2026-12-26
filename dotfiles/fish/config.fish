# Editor
set -gx EDITOR nvim
set -gx VISUAL nvim

if status is-interactive
    # Starship custom prompt
    command -v starship &> /dev/null && starship init fish | source

    # Direnv + Zoxide
    command -v direnv &> /dev/null && direnv hook fish | source
    command -v zoxide &> /dev/null && zoxide init fish --cmd cd | source

    # Better ls
    command -v eza &> /dev/null && alias ls='eza --icons --group-directories-first -1'

    # Abbrs
    abbr lg 'lazygit'
    abbr gd 'git diff'
    abbr ga 'git add '
    abbr gc 'git commit -am'
    abbr gcn 'git commit -m'
    abbr gcp 'git commit --amend --no-edit'
    abbr gce 'git commit --amend'
    abbr gcl 'git clone'
    abbr gco 'git checkout'
    abbr gl 'git log --oneline'
    abbr gs 'git status'
    abbr gst 'git stash'
    abbr gsp 'git stash pop'
    abbr gp 'git push'
    abbr gpl 'git pull'
    abbr gsw 'git switch'
    abbr gsm 'git switch main'
    abbr gsh 'git show'
    abbr gb 'git branch'
    abbr gbd 'git branch -d'
    abbr gf 'git fetch'
    abbr grr 'git reset --hard'
    abbr wt 'git worktree'

    abbr l 'ls'
    abbr ll 'ls -l'
    abbr la 'ls -a'
    abbr lla 'ls -la'

    abbr ee yazi
    abbr vv nvim
    abbr op opencode
    abbr bt btop
    abbr ff fastfetch
    abbr reload 'source ~/.config/fish/config.fish'
    abbr zd 'zeditor ./'
    abbr hrds 'herdr session'

    # Custom colours
    cat ~/.local/state/caelestia/sequences.txt 2> /dev/null

    # For jumping between prompts in foot terminal
    function mark_prompt_start --on-event fish_prompt
        echo -en "\e]133;A\e\\"
    end
end

# This config used to source ~/.config/caelestia/user-config.fish. That path is
# the active shell's settings dir, swapped between caelestia and novae, and
# novae's copy has no user-config.fish — so `op`, `ee`, `vv`, `zd`, the fnm
# hook and the editor vars silently vanished whenever novae was active. dcli
# owns the shell-agnostic config; the shell's dir is not a dependency.

# Paths
fish_add_path $HOME/.druk/bin
fish_add_path $HOME/flutter/flutter/bin
fish_add_path $HOME/.opencode/bin
fish_add_path $HOME/.npm-global/bin
fish_add_path $HOME/.local/bin

# fnm
command -v fnm &> /dev/null && fnm env --shell fish | source

# bun
set --export BUN_INSTALL "$HOME/.bun"
set --export PATH $BUN_INSTALL/bin $PATH

# forge (Rust compiler backend)
fish_add_path --prepend $HOME/.forge/bin
