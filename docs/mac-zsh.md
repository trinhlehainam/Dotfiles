# macOS zsh

Use macOS’s bundled `/bin/zsh`. Install chezmoi and Bun. From the checkout you want to apply, preview the three shell files.

```sh
chezmoi -S "$PWD" diff ~/.zprofile ~/.zshrc ~/.zsh_aliases
```

Carry over any local settings you need, then apply the files and start a login shell.

```sh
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
| `y` | Open Yazi and keep its final directory. Requires Yazi. |
| `sleep 1; alert` | Test a desktop notification. Check Notification Center if it is missing. |

Zsh starts a separate history in `~/.zsh_history`. Atuin users can set `history_filter` separately. Homebrew uses the native Apple Silicon or Intel prefix for the running shell.

When installed, eza, bat, and ripgrep supply the `ls`, `cat`, and `grep` aliases. The `rm -Iv` alias requires macOS 12.3 or later.

From the checkout, check a startup file with `zsh -n home/dot_zshrc` and run the shell tests with `bun test scripts/mac-zsh.test.ts`. [Startup configuration](../home/dot_zshrc) and [aliases](../home/dot_zsh_aliases)
