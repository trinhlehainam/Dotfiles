# Language tools

Use Neovim 0.12 or later. Open a source file to install its editing tools. Mason installs the tools in the background. Install the language runtime yourself. Parser builds also require a compiler and Tree-sitter CLI. [Parser prerequisites](https://github.com/nvim-treesitter/nvim-treesitter#requirements)

| Task | Command |
| --- | --- |
| Diagnose an installation | `:MasonLog` or `:checkhealth mason` |
| Retry a failed package | `:MasonInstall <package>`. Reopen the file if needed. For Bash diagnostics, check both `bash-language-server` and `shellcheck`. |
| Retry a parser | Check `:TSLog`, run `:TSInstall <parser>` and reopen the file. Use `:TSInstall! <parser>` to replace missing queries. |
| Retry a debug session | Install the adapter named in the warning, then launch again. Restart Neovim if neotest still shows a pending run. |
| Run linters manually | `:Lint` |
| Install or update all configured tools | `:MasonToolsInstall` or `:MasonToolsUpdate` |
| Update installed parsers | `:TSUpdate` |

If another Neovim instance is installing the same tool, let it finish and reopen the file. Keep your own `lazy-lock.json` for `:Lazy restore`.
