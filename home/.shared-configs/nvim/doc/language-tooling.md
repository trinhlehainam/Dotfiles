# Language tools

Use Neovim 0.12 or later. The configuration is tested on 0.12.7 and 0.13.0. Open a source file to install its editing tools. Mason installs the tools in the background. Install the language runtime yourself. Parser builds also require a compiler and Tree-sitter CLI. [Parser prerequisites](https://github.com/nvim-treesitter/nvim-treesitter#requirements)

Opening a supported file requests its tools. Once the required packages are ready, its server attaches to the open buffer. Missing parsers also start highlighting in place. Reopen a file to pick up a grammar installed later for a code fence. Debug adapters for Go, PHP, Python and Rust install on the first debug request.

Mason moves the package into place, creates its links under `bin`, `opt` and `share` as needed, then writes `mason-receipt.json`. The configuration waits for that receipt. Concurrent requests in one Neovim session share a single installation, including one started from the Mason UI.

On Windows, a file in the staging directory can stay locked briefly after extraction. If the move fails, Neovim retries it in the background before Mason creates links. This reuses the download. If the lock persists, check `:MasonLog` and retry with `:MasonInstall <package>` once the files are free.

Biome requires a `biome.json` or `biome.jsonc` file, or an `@biomejs/biome` dependency. Tailwind requires a `tailwind.config.{js,cjs,mjs,ts,cts,mts}` file or a `tailwindcss` dependency. Reopen affected files after adding either tool to a project. Ansible support starts only when `ansible` is installed. On native Windows it uses syntax validation and skips `ansible-lint`.

PowerShell uses `pwsh` when available and falls back to Windows PowerShell on Windows. In a terminal, powershell.nvim provides the interactive console. Headless Windows sessions use [Editor Services over standard I/O](https://github.com/PowerShell/PowerShellEditorServices#standard-input-and-output) for language features without launching a console.

On Windows, the built-in JavaScript, TypeScript, JSX, TSX and Vue formatters allow up to three seconds on save so prettierd has time to start. If formatting hangs, the save can wait that long. Adding prettierd to another filetype in project settings does not change its timeout. StyLua and rustywind run directly when their Mason launchers match the known templates. Other launchers and project arguments stay in effect.

Shell scripts are not formatted on save, because automatic quoting can change what a script does. To opt in for a project, install `shfmt` or `shellharden` and list it under `filetypes.sh.formatters` in `.nvim/tooling.json`. [Project settings](project-settings.md)

| Task | Command |
| --- | --- |
| Diagnose an installation | `:MasonLog` or `:checkhealth mason` |
| Retry a failed package | `:MasonInstall <package>`. Reopen the file if needed. For Bash diagnostics, check both `bash-language-server` and `shellcheck`. |
| Retry a parser | Check `:TSLog`, run `:TSInstall <parser>` and reopen the file. Use `:TSInstall! <parser>` to replace missing queries. |
| Retry a debug session | Install the adapter named in the warning, then launch again. Restart Neovim if neotest still shows a pending run. |
| Run linters for the current buffer | `:Lint`, even when linting on save is off |
| Control linting on save for all buffers in this session | `:LintEnable`, `:LintDisable` or `:LintToggle` |
| Install or update all configured tools | `:MasonToolsInstall` or `:MasonToolsUpdate` |
| Update installed parsers | `:TSUpdate` |

For JSX, TSX and Vue, saving runs Markuplint when a parent folder contains a Markuplint config or a `package.json` with a `markuplint` key or dependency. For manifests larger than 1 MiB, the editor lets Markuplint decide. Listing the linter or changing its arguments in `.nvim/tooling.json` also enables it. Use `:Lint` to run the configured linters manually.

By default, nvim-lint skips `php`, `sh` and `bash` buffers on save. When linting on save is enabled for the session, set `lint_on_save` under `defaults` or a filetype in `.nvim/tooling.json` to override the language default. [Project settings](project-settings.md)

In Obsidian notes, completion inside an unfinished `[[link` waits for a 300 ms pause before searching the vault. This reduces repeated searches while typing. A pause on a common prefix can still trigger a slow search.

Tailwind's `suggestCanonicalClasses` hints are off because checking them delays the first completions in Tailwind v4 projects. To see which classes have a shorter form, set `"tailwindCSS.lint.suggestCanonicalClasses": "warning"` in `.vscode/settings.json` next to the `tailwind.config.*` or `package.json` that enables Tailwind, then run `:lsp restart`. In a monorepo that is the package's folder, not the repository root.

In a PHP buffer with Intelephense attached, run `:IntelephenseIndexWorkspace` to reindex that workspace. It requests a graceful stop, then starts a replacement that can initialize while the old client is shutting down. Use `:IntelephenseIndexWorkspace!` to also request a cache clear.

Unused PHP symbol hints keep their previous counts while you type. Neovim checks visible buffers 100 ms after a save or after three seconds without edits. It waits for indexing to finish, or for 30 seconds without a progress report. If indexing finishes later, Neovim corrects those counts.

If a PHP project stores other checkouts in a top-level `worktrees/` directory, Intelephense can index every copy. Add `worktrees/**` to `intelephense.files.exclude` in that project's `.vscode/settings.json` only if the parent workspace can ignore those files. This leaves `src/worktrees/` visible. Open a worktree as its own workspace to index it separately.

If the project has no exclusion list, merge the [PHP worktree example](examples/php-worktrees.json) into its settings. A custom list replaces the [Intelephense 1.18.5 defaults](https://github.com/bmewburn/vscode-intelephense/blob/v1.18.5/package.json#L142-L160), so check for new defaults after upgrades. From a PHP buffer in the parent workspace, run `:ProjectSettingsReload` and `:IntelephenseIndexWorkspace`, then check that a workspace symbol search returns the intended copy.

After an automatic install fails, the installer warns once and skips further automatic attempts for that package in the current session. Each failed debug launch also reports the unavailable adapter. Check `:MasonLog`, then retry with `:MasonInstall <package>`. A successful retry can activate tools for matching open buffers once their dependencies are ready.

If another Neovim instance is installing the tool, let it finish and reopen the file so the configuration picks up the receipt.

## Filetype shortcuts

- In `Cargo.toml`, `<leader>cu` updates one crate or the selection. `<leader>ca` replaces `<leader>cua` for updating all crates. Use `<leader>cA` to upgrade all crates.
- In PHP and Blade files, `<leader>lO` (capital O) opens Laravel resources. `<leader>lo` toggles the location list in every filetype.
- With `vtsls` attached, `:TypeScriptVersion` selects a TypeScript SDK. See [project trust and Rust workspace settings](project-settings.md#typescript-and-vue).

## Updating an existing install

Back up `lazy-lock.json` before changing plugin pins. For this upgrade, run `:Lazy update rustaceanvim crates.nvim`. The configuration selects rustaceanvim 9.x and tracks the moving `main` branch of crates.nvim. The tested versions were 9.2.4 and `c5c50753`, respectively. Verify the selected revisions and review any unrelated lockfile changes before running `:Lazy restore`. Restoring an old lock can bring back the previous revisions. Review the removal list and save any local plugin edits before using `:Lazy clean`. [Compatibility pins](../tests/README.md#compatibility-pins)

If your checkouts still use the old Mason and Mini URLs, save any local changes in those two plugin directories first. Run `:Lazy restore mason.nvim mini.nvim` to reinstall them once from `mason-org/mason.nvim` and `nvim-mini/mini.nvim` at the revisions in your lockfile. Mason keeps installed tools separately under `stdpath('data')/mason`.

## Test discovery

The first `:Neotest` command reads every test file in the project, so the summary and suite totals are complete. It skips Composer's `vendor` folder. Neotest then lists no package tests, although running the project root still passes that folder to PHPUnit. Run your `tests` folder instead.

In a large project you can turn discovery off to get the first result sooner. Run this from the project root before the first `:Neotest` command of the session. Do not use it for Rust or Plenary projects.

```vim
:lua require('neotest').setup_project(vim.fn.getcwd(), { discovery = { enabled = false } })
```

Neotest then knows only the test files you have opened:

- A folder or suite run can look green while a test in an unopened file failed. Check `:Neotest output-panel`.
- A folder without an open test file reports `No tests found`.
- The first `:Neotest run` may do nothing. Run it again.
