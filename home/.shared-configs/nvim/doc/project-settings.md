# Project settings

Copy the examples you need into your project. Review unfamiliar repositories before opening them. Project settings can run programs, including formatter, linter and debug commands.

| Project file | Purpose | Example |
| --- | --- | --- |
| `.vscode/settings.json` | File associations, per-language indentation, format on save and supported LSP settings | [Editor settings](examples/settings.json) |
| `.nvim/tooling.json` | Formatter and linter names, arguments and save behavior | [Tooling settings](examples/tooling.json) |
| `.vscode/launch.json` | Debug configurations | [Listen for Xdebug](examples/launch.json) |

Editor and tooling settings come from the nearest parent with `.git`, `.jj`, `.nvim` or `.vscode`. A nested project uses its own settings. Editor settings accept JSONC. Use standard JSON for the tooling and debug examples.

In `files.associations`, patterns without a slash match the filename. Patterns with a slash match the project-relative path. Matching is case-sensitive. Exact filenames take precedence over globs, followed by simple extension patterns.

Use Neovim filetype names in editor blocks, such as `[php]`. Check a buffer with `:set filetype?`. A single-language block overrides a shared block such as `[html][php]` for that language. For a compound filetype such as `html.php`, settings apply in order from `html` to `php` to `html.php`.

Tool lists extend globally configured tools. Use `args` to replace arguments or `args_append` to add them. Filetype settings override tooling defaults. Disabling `format_on_save` in tooling disables automatic formatting even when the editor enables it. In the examples PHP uses four spaces, formats on demand and lints on save.

After editing these files, run `:ProjectSettingsReload`. Restart the affected LSP client with `:lsp restart`. Rust has separate reload commands below. Inspect the buffer with `:setlocal expandtab? tabstop? shiftwidth? softtabstop?`, `:ConformInfo` or `:Codesettings show`. Configuration warnings appear in the Noice history (`<leader>nh`). With several workspaces open, attaching a buffer can send its `lua_ls` or `jsonls` settings to every running client with that server name.

## TypeScript and Vue

The `vtsls` client starts with bundled TypeScript. A project can configure hints and diagnostics. Its `.vscode/settings.json` cannot opt into a workspace SDK or replace the configured TypeScript, Node or plugin paths.

To use a trusted project's TypeScript installation, run `:TypeScriptVersion` in an attached JavaScript, TypeScript or Vue buffer and choose the workspace version. This runs code from the project. The selection applies to the running client. Use the same command to switch back. Vue support stays enabled with either SDK.

## Cargo workspaces

Cargo determines the workspace root. For settings, the first Rust file that starts the client determines where the search begins. Neovim looks up from its directory for the nearest `.vscode` and stops at `.git` or `.jj`. A member's `.vscode/settings.json` takes precedence over the workspace file. Other members sharing the client use the same settings.

Run `:RustAnalyzer reloadSettings` after changing features or checker settings. Neovim ignores `rust-analyzer.server.path` in both workspace and member settings. To choose a different analyzer, set `server.cmd` in your personal rustaceanvim configuration and restart Neovim. Review the project before opening it. [rust-analyzer can run build scripts and procedural macros](https://rust-analyzer.github.io/book/security.html).

## Debugging

Go launch configurations with `"mode": "auto"` use test mode for a `_test.go` target and debug mode otherwise. For directory targets, the active filename determines the mode. Launch variables expand once.

For Xdebug, match the port to your server and map its source directory to your local workspace. Start Neovim in the workspace root or run `:tcd /path/to/workspace`. Open a PHP file, press F5 and choose **Listen for Xdebug**. [PHP adapter settings](https://github.com/xdebug/vscode-php-debug#supported-launchjson-settings)

## Staging with Diffview

In a Git diff, writing the index pane stages the edited lines. Neovim preserves the staged file's LF or CRLF endings, final newline and UTF-8 byte order mark (BOM). Restoring the first hunk from a commit copies only the text, so the index keeps its own BOM. When a merge conflict includes the first line, accepting a side also takes the BOM inside its conflict markers.

When Git manages `working-tree-encoding`, the index stays UTF-8. Otherwise, a CP932 working file can help identify staged bytes that are also valid UTF-8. Diffview uses CP932 when only that reading matches an unchanged non-ASCII line in the working buffer. If the staged file contains only ASCII, restoring deleted Japanese lines from a CP932 commit also restores their encoding. A change between UTF-8 and CP932 requires the complete working text so a single hunk cannot convert unrelated lines.

For mixed line endings, an unsafe conversion or an intentional change to the BOM or final newline, review the working file and stage the whole file from the file panel. Use the panel too when Diffview shows a read-only placeholder for an empty file.

A rejected hunk write leaves the index unchanged. Save any edits you want to keep before closing that pane. Check the result with `git diff --cached -- <path>`.
