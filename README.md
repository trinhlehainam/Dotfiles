# Dotfiles

Neovim, WezTerm and shell settings for Windows, macOS and Linux. Install Git, chezmoi and Bun, then preview and apply the files you want.

```sh
chezmoi init https://github.com/trinhlehainam/Dotfiles.git
chezmoi diff
chezmoi apply
```

After changing the bootstrap hook, regenerate your active chezmoi configuration. [Hook template](home/.chezmoi.toml.tmpl)

- [macOS shell setup](docs/mac-zsh.md)
- [Neovim project settings](home/.shared-configs/nvim/doc/project-settings.md)
- [Neovim tool installation and recovery](home/.shared-configs/nvim/doc/language-tooling.md)
- [WezTerm shortcuts](home/dot_config/wezterm/README.md) and [tmux pane navigation](home/.shared-configs/nvim/doc/smart-splits.md)
- [Neovim checks](home/.shared-configs/nvim/tests/README.md)

For the repository’s TypeScript tools, run `pnpm install --frozen-lockfile`, `pnpm run typecheck` and `pnpm test`.
