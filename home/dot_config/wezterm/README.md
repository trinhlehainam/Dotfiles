# WezTerm shortcuts

| Shortcut | Action |
| --- | --- |
| `Ctrl-h/j/k/l` | Move between panes. |
| `Alt-,/./u/d` | Resize panes. |
| `Ctrl+Shift+V` | Paste clipboard text. |
| `Ctrl+Shift+I` | In a Windows WezTerm WSL pane, save the clipboard image under `/tmp/wezterm-smart-paste/` and insert its `@path`. |

Run `:checkhealth smart-splits` in Neovim to diagnose pane navigation.

## References / inspiration

This configuration draws on the following projects and implementation notes.

- https://github.com/KevinSilvester/wezterm-config
- https://github.com/mrjones2014/smart-splits.nvim (concept for “smart” pane navigation/resizing)
- https://github.com/pasanec/wezterm_win/blob/main/wezterm.lua (silent executable detection patterns)
- https://github.com/wezterm/wezterm/issues/5963#issuecomment-2533250740 (background process checks)
