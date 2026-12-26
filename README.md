# Dotfiles

Neovim, WezTerm and shell settings for Windows, macOS and Linux. Install Git, Bun and chezmoi (2.68.0 or later on Linux and macOS), then preview and apply the files you want.

```sh
chezmoi init https://github.com/trinhlehainam/Dotfiles.git
chezmoi diff
chezmoi apply
```

Edit Neovim and Yazi in `home/.shared-configs/nvim/` and `home/.shared-configs/yazi/`. On Linux and macOS, chezmoi deploys those files directly, as [externals](https://www.chezmoi.io/reference/special-files/chezmoiexternal-format/) that a hook lists in `home/.shared-configs.json`. On Windows, the hook generates a template wrapper for each file. Edit WezTerm directly in `home/dot_config/wezterm/`.

Do not use `chezmoi edit`, `merge` or `add` on the shared files. `chezmoi re-add` skips them. On Windows, the next chezmoi command overwrites text saved to a wrapper. On Linux and macOS, the next command stops, says where the text belongs and prints the command that deletes the leftover. There, `chezmoi merge-all` stops first if it would merge several shared files from one directory, because each merge would overwrite the one before.

To add a shared tool, create `home/.shared-configs/<tool>/` and put its configuration files there. File names cannot use chezmoi attributes such as `executable_`. Register the source directory and its Unix and Windows targets. [Tool registry](scripts/tools.config.ts)

Add the Windows `home/<wrapperRoot>` path to `.gitignore`, and `home/<wrapperRoot>/**/*.tmpl` for the Unix path. Use `targetPrefix` paths in `home/.chezmoiignore` so Windows skips the Unix destination and macOS and Linux skip the Windows destination. The existing `AppData` rule covers Windows destinations under that directory. [Git ignore rules](.gitignore) and [chezmoi platform rules](home/.chezmoiignore)

After editing the bootstrap hook in your active source checkout, run `chezmoi init` to regenerate your chezmoi configuration. To regenerate just the generated files and removal manifest, run `pnpm run reconcile:configs` from the repository root. Preview the result with `chezmoi diff`. [Hook template](home/.chezmoi.toml.tmpl)

- [macOS shell setup](docs/mac-zsh.md)
- [Sharing checks across worktrees and agents](docs/verification.md)
- [Neovim project settings](home/.shared-configs/nvim/doc/project-settings.md)
- [Neovim tool installation and recovery](home/.shared-configs/nvim/doc/language-tooling.md)
- [WezTerm shortcuts](home/dot_config/wezterm/README.md) and [tmux pane navigation](home/.shared-configs/nvim/doc/smart-splits.md)
- [Neovim checks](home/.shared-configs/nvim/tests/README.md)

The repository’s TypeScript tools require Bun and pnpm. From the repository root, run `pnpm install --frozen-lockfile`, `pnpm run typecheck` and `pnpm test`.

Bun discovers tests under `scripts/` in the current checkout. Keep new tooling tests there. To run one file, use `bun test ./scripts/worktree-dev.test.ts`. To test another worktree, run the checks from its root.
