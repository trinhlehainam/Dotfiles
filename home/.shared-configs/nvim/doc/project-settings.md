# Project settings

Copy the examples you need into your project. Use tooling settings only in repositories whose formatter and linter commands you trust.

| Project file | Purpose | Example |
| --- | --- | --- |
| `.vscode/settings.json` | File associations, per-language indentation, format on save and supported LSP settings | [Editor settings](examples/settings.json) |
| `.nvim/tooling.json` | Formatter and linter names, arguments and save behavior | [Tooling settings](examples/tooling.json) |
| `.vscode/launch.json` | Debug configurations | [Listen for Xdebug](examples/launch.json) |

Editor and tooling settings come from the nearest parent with `.git`, `.jj`, `.nvim` or `.vscode`. A nested project uses its own settings. Editor settings accept JSONC. Use standard JSON for the tooling and debug examples.

In `files.associations`, patterns without a slash match the filename. Patterns with a slash match the project-relative path. Matching is case-sensitive. Exact filenames take precedence over globs, followed by simple extension patterns.

Use Neovim filetype names in editor blocks, such as `[php]`. Check a buffer with `:set filetype?`. A single-language block overrides a shared block such as `[html][php]` for that language. For a compound filetype such as `html.php`, settings apply in order from `html` to `php` to `html.php`.

Tool lists extend globally configured tools. Use `args` to replace arguments or `args_append` to add them. Filetype settings override tooling defaults. Disabling `format_on_save` in tooling disables automatic formatting even when the editor enables it. In the examples PHP uses four spaces, formats on demand and lints on save.

Formatters run before the file is written and have 500 ms. PHP, Blade and C# formatters are slower. On a local Linux disk, a file with one such formatter is formatted just after the save and written a second time. If you edit, close or externally change the file before they finish, it stays as saved until the next save. When you quit, Neovim waits up to three seconds for them. If a commit or build right after a save must see the formatted file, set `format_on_save` to `"before"` in the tooling settings. Each save then waits up to three seconds.

After editing the files, run `:ProjectSettingsReload`. Restart the affected LSP client with `:lsp restart`. Inspect the buffer with `:setlocal expandtab? tabstop? shiftwidth? softtabstop?`, `:ConformInfo` or `:Codesettings show`. Configuration warnings appear in `:messages`. With several workspaces open, attaching a buffer can send its `lua_ls` or `jsonls` settings to every running client with that server name.

For Xdebug, match the port to your server and map its source directory to your local workspace. Start Neovim in the workspace root or run `:tcd /path/to/workspace`. Open a PHP file, press F5 and choose **Listen for Xdebug**. [PHP adapter settings](https://github.com/xdebug/vscode-php-debug#supported-launchjson-settings)
