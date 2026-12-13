# Language tools

Use Neovim 0.12 or later. The configuration is tested on 0.12.7 and 0.13.0. Open a source file to install its editing tools. Mason installs the tools in the background. Install the language runtime yourself. Parser builds also require a compiler and Tree-sitter CLI. [Parser prerequisites](https://github.com/nvim-treesitter/nvim-treesitter#requirements)

Opening a supported file requests its tools. Once the required packages are ready, its server attaches to the open buffer. Missing parsers also start highlighting in place. Reopen a file to pick up a grammar installed later for a code fence. Debug adapters for Go, PHP, Python and Rust install on the first debug request.

Mason moves the package into place, creates its links under `bin`, `opt` and `share` as needed, then writes `mason-receipt.json`. The configuration waits for that receipt. Concurrent requests in one Neovim session share a single installation, including one started from the Mason UI.

Biome requires a `biome.json` or `biome.jsonc` file, or an `@biomejs/biome` dependency. Tailwind requires a `tailwind.config.{js,cjs,mjs,ts,cts,mts}` file or a `tailwindcss` dependency. Reopen affected files after adding either tool to a project. On native Windows, Ansible uses syntax validation when `ansible` is installed and skips `ansible-lint`.

| Task | Command |
| --- | --- |
| Diagnose an installation | `:MasonLog` or `:checkhealth mason` |
| Retry a failed package | `:MasonInstall <package>`. Reopen the file if needed. For Bash diagnostics, check both `bash-language-server` and `shellcheck`. |
| Retry a parser | Check `:TSLog`, run `:TSInstall <parser>` and reopen the file. Use `:TSInstall! <parser>` to replace missing queries. |
| Retry a debug session | Install the adapter named in the warning, then launch again. Restart Neovim if neotest still shows a pending run. |
| Run linters manually | `:Lint` |
| Install or update all configured tools | `:MasonToolsInstall` or `:MasonToolsUpdate` |
| Update installed parsers | `:TSUpdate` |

After an automatic install fails, the installer warns once and skips further automatic attempts for that package in the current session. Each failed debug launch also reports the unavailable adapter. Check `:MasonLog`, then retry with `:MasonInstall <package>`. A successful retry can activate tools for matching open buffers once their dependencies are ready.

If another Neovim instance is installing the tool, let it finish and reopen the file so the configuration picks up the receipt.

On an existing install, back up your `lazy-lock.json` before applying plugin pin changes. Run `:Lazy update <plugin>` for each changed pin. Check that the updated lock records the intended revisions and that no unrelated entry changed before running `:Lazy restore`. Reinstalling from an old lock can bring back the previous revisions. [Compatibility pins](../tests/README.md#compatibility-pins)

If your checkouts still use the old Mason and Mini URLs, save any local changes in those two plugin directories first. Run `:Lazy restore mason.nvim mini.nvim` to reinstall them once from `mason-org/mason.nvim` and `nvim-mini/mini.nvim` at the revisions in your lockfile. Mason keeps installed tools separately under `stdpath('data')/mason`.
