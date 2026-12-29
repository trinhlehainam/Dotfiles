# Dotfiles

Neovim, WezTerm and shell settings for Windows, macOS and Linux. Install Git, chezmoi and Bun, then preview and apply the files you want.

```sh
chezmoi init https://github.com/trinhlehainam/Dotfiles.git
chezmoi diff
chezmoi apply
```

Edit Neovim and Yazi in `home/.shared-configs/nvim/` and `home/.shared-configs/yazi/`. The hook generates their Unix and Windows wrappers from those sources. Edit WezTerm directly in `home/dot_config/wezterm/`.

To add a shared tool, create `home/.shared-configs/<tool>/` and put its configuration files there. Register the source directory and its Unix and Windows targets. [Tool registry](scripts/tools.config.ts)

Add both `home/<wrapperRoot>` paths to `.gitignore`. Use `targetPrefix` paths in `home/.chezmoiignore` so Windows skips the Unix destination and macOS and Linux skip the Windows destination. The existing `AppData` rule covers Windows destinations under that directory. [Git ignore rules](.gitignore) and [chezmoi platform rules](home/.chezmoiignore)

After editing the bootstrap hook in your active source checkout, run `chezmoi init` to regenerate your chezmoi configuration. To regenerate just the wrappers and removal manifest, run `pnpm run reconcile:configs` from the repository root. Preview the result with `chezmoi diff`. [Hook template](home/.chezmoi.toml.tmpl)

- [macOS shell setup](docs/mac-zsh.md)
- [Sharing checks across worktrees and agents](docs/verification.md)
- [Neovim project settings](home/.shared-configs/nvim/doc/project-settings.md)
- [Neovim tool installation and recovery](home/.shared-configs/nvim/doc/language-tooling.md)
- [WezTerm shortcuts](home/dot_config/wezterm/README.md) and [tmux pane navigation](home/.shared-configs/nvim/doc/smart-splits.md)
- [Neovim checks](home/.shared-configs/nvim/tests/README.md)

With eza installed, Bash, Zsh, PowerShell and Nushell use `ll` for a long listing and `lt` for a two-level tree. Use `llg` or `ltg` to include Git status. This keeps everyday listings fast in large repositories.

In PowerShell, `ls` accepts eza options and translates `-Force` and `-Recurse` to `--all` and `--recurse`. Use `ls '--' -Force` for a path named `-Force`. Use `Get-ChildItem` for other PowerShell parameters or file objects.

The repository’s TypeScript tools require Bun and pnpm. From the repository root, run `pnpm install --frozen-lockfile`, `pnpm run typecheck` and `pnpm test`.

Bun discovers tests under `scripts/` in the current checkout. Keep new tooling tests there. To run one file, use `bun test ./scripts/worktree-dev.test.ts`. To test another worktree, run the checks from its root.
