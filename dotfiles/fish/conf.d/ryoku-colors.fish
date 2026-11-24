# Ryoku palette for fish and fzf. Rendered by the theme daemon; do not edit.
#
# Dropped straight into conf.d, which fish sources on its own, so nothing in the
# shipped config has to include it. Your ~/.config/fish/user.fish loads last and
# still wins.

# Syntax highlighting.
set -g fish_color_normal e7e0e8
set -g fish_color_command d3bbfd
set -g fish_color_keyword f1b7c4
set -g fish_color_quote cdc2db
set -g fish_color_redirection cbc4cf
set -g fish_color_end f1b7c4
set -g fish_color_error ffb4ab
set -g fish_color_param e7e0e8
set -g fish_color_option cbc4cf
set -g fish_color_comment cbc4cf
set -g fish_color_selection --background=503c74
set -g fish_color_operator f1b7c4
set -g fish_color_escape cdc2db
set -g fish_color_autosuggestion cbc4cf
set -g fish_color_cancel ffb4ab
set -g fish_color_search_match --background=503c74
set -g fish_color_valid_path --underline

# Completion pager.
set -g fish_pager_color_progress cbc4cf
set -g fish_pager_color_prefix d3bbfd
set -g fish_pager_color_completion e7e0e8
set -g fish_pager_color_description cbc4cf
set -g fish_pager_color_selected_background --background=503c74

# fzf takes the same palette, so Ctrl-R and Ctrl-T match the terminal they open
# in. Appended to whatever options are already set rather than replacing them.
set -gx FZF_DEFAULT_OPTS "$FZF_DEFAULT_OPTS \
--color=fg:#e7e0e8,bg:-1,hl:#d3bbfd \
--color=fg+:#e7e0e8,bg+:#503c74,hl+:#d3bbfd \
--color=info:#cdc2db,prompt:#d3bbfd,pointer:#f1b7c4 \
--color=marker:#f1b7c4,spinner:#cdc2db,header:#cbc4cf \
--color=border:#49454e"
