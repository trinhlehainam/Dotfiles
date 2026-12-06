# macOS zsh

Use macOS’s bundled `/bin/zsh`. Install chezmoi and Bun. From the checkout you want to apply, review the three shell files and carry over any local settings you need.

```sh
chezmoi -S "$PWD" diff ~/.zprofile ~/.zshrc ~/.zsh_aliases
chezmoi -S "$PWD" apply ~/.zprofile ~/.zshrc ~/.zsh_aliases
exec /bin/zsh -l
```

| Key or command | Action |
| --- | --- |
| `jk` | Enter vi command mode. |
| `gh` / `gl` | Move to the start / end of the line in command mode. |
| Ctrl-L | Clear the screen. |
| Ctrl-R | Search Atuin history in insert mode and fzf history in command mode when both are installed. |
| `history` | Show loaded history with timestamps. |
| `y` | Open Yazi and keep its final directory. |
| `sleep 1; alert` | Test a desktop notification. Check Notification Center if it is missing. |

Zsh starts a separate history in `~/.zsh_history`. Atuin users can set `history_filter` separately. Homebrew uses the native Apple Silicon or Intel prefix for the running shell.
