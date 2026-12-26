# Dotfiles

Neovim, WezTerm and shell settings for Windows, macOS and Linux. Install Git, chezmoi 2.68.0 or later and Bun, then preview and apply the files you want.

```sh
chezmoi init https://github.com/trinhlehainam/Dotfiles.git
chezmoi diff
chezmoi apply
```

Edit Neovim and Yazi in `home/.shared-configs/nvim/` and `home/.shared-configs/yazi/`. chezmoi deploys those files directly, as [externals](https://www.chezmoi.io/reference/special-files/chezmoiexternal-format/) that a hook lists in `home/.shared-configs.json`. Edit WezTerm directly in `home/dot_config/wezterm/`.

Edit the shared files themselves in `home/.shared-configs/`. `chezmoi edit`, `merge` and `add` stop on shared files and name the file to edit, and `chezmoi re-add` skips them. You can add other files to the same directories as usual, one at a time. If a file in the chezmoi source clashes with a shared file, chezmoi stops and prints the command that removes it. Move any changes you want to keep first.

To add a shared tool, create `home/.shared-configs/<tool>/` and put its configuration files there. File names are used as they are: chezmoi prefixes such as `executable_` have no effect. For a file that needs one, move it to an ordinary source file such as `home/dot_config/<tool>/executable_run.sh`. Register the source directory and its Unix and Windows targets. [Tool registry](scripts/tools.config.ts)

After editing the bootstrap hook in your active source checkout, run `chezmoi init` to regenerate your chezmoi configuration. To regenerate just the file list and removal manifest, run `pnpm run reconcile:configs` from the repository root. Preview the result with `chezmoi diff`. [Hook template](home/.chezmoi.toml.tmpl)

- [macOS shell setup](docs/mac-zsh.md)
- [Neovim project settings](home/.shared-configs/nvim/doc/project-settings.md)
- [Neovim tool installation and recovery](home/.shared-configs/nvim/doc/language-tooling.md)
- [WezTerm shortcuts](home/dot_config/wezterm/README.md) and [tmux pane navigation](home/.shared-configs/nvim/doc/smart-splits.md)
- [Neovim checks](home/.shared-configs/nvim/tests/README.md)

The repository’s TypeScript tools require Bun and pnpm. From the repository root, run `pnpm install --frozen-lockfile`, `pnpm run typecheck` and `pnpm test`.
