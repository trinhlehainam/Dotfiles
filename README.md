# Dotfiles

Neovim, WezTerm and shell settings for Windows, macOS and Linux. Install Git, chezmoi and Bun, then preview and apply the files you want.

```sh
chezmoi init https://github.com/trinhlehainam/Dotfiles.git
chezmoi diff
chezmoi apply
```

Edit Neovim and Yazi in `home/.shared-configs/nvim/` and `home/.shared-configs/yazi/`. The hook generates their Unix and Windows wrappers from those sources. Edit WezTerm directly in `home/dot_config/wezterm/`.

To add a shared tool, create `home/.shared-configs/<tool>/` and put its configuration files there. Then register the source directory and its Unix and Windows targets in the [tool registry](scripts/tools.config.ts).

After editing the bootstrap hook in your active source checkout, run `chezmoi init` to regenerate your chezmoi configuration. To regenerate just the wrappers and removal manifest, run `pnpm run reconcile:configs` from the repository root. Preview the result with `chezmoi diff`. [Hook template](home/.chezmoi.toml.tmpl)

- [macOS shell setup](docs/mac-zsh.md)
- [Neovim project settings](home/.shared-configs/nvim/doc/project-settings.md)
- [Neovim tool installation and recovery](home/.shared-configs/nvim/doc/language-tooling.md)
- [WezTerm shortcuts](home/dot_config/wezterm/README.md) and [tmux pane navigation](home/.shared-configs/nvim/doc/smart-splits.md)
- [Neovim checks](home/.shared-configs/nvim/tests/README.md)

The repository’s TypeScript tools require Bun and pnpm. From the repository root, run `pnpm install --frozen-lockfile`, `pnpm run typecheck` and `pnpm test`.
