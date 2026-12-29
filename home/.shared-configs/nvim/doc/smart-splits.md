# Smart splits

Use `Ctrl-h/j/k/l` to move between panes and `Alt-,/./u/d` to resize. Resizing defaults to three cells and accepts a count.

1. Reload WezTerm and open a new pane.
2. Open Neovim and run `:Lazy install`.
3. Reload tmux, press `Ctrl-a I` to install the TPM backend, then reload tmux again.
4. Restart Neovim and run `:checkhealth smart-splits`. Detach and reattach existing SSH or WSL tmux clients.

With these Bash or Zsh aliases and tmux 3.2 or newer, typing `tmux` opens the first pane while TPM loads. Pane navigation and resize keys become available when their plugin finishes loading. Use `command tmux` to wait for all plugins. Launches with arguments and configuration reloads already wait.

Use tmux for remote Neovim sessions. At the edge, navigation wraps to a pane inside the same tmux window. To diagnose routing, run `tmux display-message -p '#{@pane-is-vim}'` in the Neovim pane. The active marker is `1`. For a direct WezTerm pane, inspect `:lua print(vim.env.WEZTERM_PANE, vim.env.SMART_SPLITS_WEZTERM)`.

Upgrade the Neovim and GUI backends together and check the keys in WezTerm. [WezTerm backend setup](https://github.com/smart-splits-nvim/backend-wezterm#install)
