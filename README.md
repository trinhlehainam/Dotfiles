# Dotfiles

Neovim, WezTerm and shell settings for Windows, macOS and Linux. Install Git, chezmoi and Bun, then preview and apply the files you want.

```sh
chezmoi init https://github.com/trinhlehainam/Dotfiles.git
chezmoi diff
chezmoi apply
```

Edit Neovim and Yazi in `home/.shared-configs/nvim/` and `home/.shared-configs/yazi/`. The hook generates plain copies for Unix and Windows from those sources. Edit WezTerm directly in `home/dot_config/wezterm/`.

`chezmoi edit`, `add`, `re-add` and `merge` write to the generated copy, not to the source. The hook never overwrites such an edit. The next chezmoi command stops and names the copy and its raw file. To keep the edit, merge it into the raw file and delete the copy. To discard it, just delete the copy.

Commits before this change generated `.tmpl` wrappers instead. Existing wrappers are replaced automatically. Before you check out an older commit, run `chezmoi status` to confirm that no copy was edited. After the checkout, delete the generated files, or chezmoi reports `inconsistent state`:

```sh
git clean -fdX home/dot_config/nvim home/dot_config/yazi home/AppData/Local/nvim home/AppData/Roaming/yazi
```

To add a shared tool, create `home/.shared-configs/<tool>/` and put its configuration files there. Register the source directory and its Unix and Windows targets. [Tool registry](scripts/tools.config.ts)

Add both `home/<wrapperRoot>` paths to `.gitignore`. Use `targetPrefix` paths in `home/.chezmoiignore` so Windows skips the Unix destination and macOS and Linux skip the Windows destination. The existing `AppData` rule covers Windows destinations under that directory. [Git ignore rules](.gitignore) and [chezmoi platform rules](home/.chezmoiignore)

After editing the bootstrap hook in your active source checkout, run `chezmoi init` to regenerate your chezmoi configuration. To regenerate just the copies and removal manifest, run `pnpm run reconcile:configs` from the repository root. Preview the result with `chezmoi diff`. [Hook template](home/.chezmoi.toml.tmpl)

- [macOS shell setup](docs/mac-zsh.md)
- [Neovim project settings](home/.shared-configs/nvim/doc/project-settings.md)
- [Neovim tool installation and recovery](home/.shared-configs/nvim/doc/language-tooling.md)
- [WezTerm shortcuts](home/dot_config/wezterm/README.md) and [tmux pane navigation](home/.shared-configs/nvim/doc/smart-splits.md)
- [Neovim checks](home/.shared-configs/nvim/tests/README.md)

The repository’s TypeScript tools require Bun and pnpm. From the repository root, run `pnpm install --frozen-lockfile`, `pnpm run typecheck` and `pnpm test`.
