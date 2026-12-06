# Project settings

Copy the examples you need into your project. Use tooling settings only in repositories whose formatter and linter commands you trust.

| Project file | Purpose | Example |
| --- | --- | --- |
| `.vscode/settings.json` | File associations, per-language indentation, format on save and supported LSP settings | [Editor settings](examples/settings.json) |
| `.nvim/tooling.json` | Formatter and linter names, arguments and save behavior | [Tooling settings](examples/tooling.json) |
| `.vscode/launch.json` | Debug configurations | [Listen for Xdebug](examples/launch.json) |

Use Neovim filetype names in language blocks, such as `[php]`. Check a buffer with `:set filetype?`. Editor and tooling settings use the nearest parent with `.git`, `.jj`, `.nvim` or `.vscode`. Use standard JSON for tooling and debug files.

Tool lists extend globally configured tools. Use `args` to replace arguments or `args_append` to add them. Filetype settings override defaults. In the examples PHP uses four spaces, formats on demand and lints on save.

After editing the files, run `:ProjectSettingsReload`. Restart the affected LSP client with `:lsp restart`. Inspect the buffer with `:setlocal expandtab? tabstop? shiftwidth? softtabstop?`, `:ConformInfo` or `:Codesettings show`. Configuration warnings appear in `:messages`. With several workspaces open, attaching a buffer can send its `lua_ls` or `jsonls` settings to every running client with that server name.

For Xdebug, match the port to your server and map its source directory to your local workspace. Start Neovim in the workspace root or run `:tcd /path/to/workspace`. Open a PHP file, press F5 and choose **Listen for Xdebug**. [PHP adapter settings](https://github.com/xdebug/vscode-php-debug#supported-launchjson-settings)
