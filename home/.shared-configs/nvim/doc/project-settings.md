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

When Git manages `working-tree-encoding`, the index stays UTF-8. Otherwise, Diffview reads staged text as UTF-8 if it is valid in both UTF-8 and CP932 (Windows Shift-JIS). The same bytes can mean `¢` in one encoding and `ﾂ｢` in the other. Matching the working file cannot resolve that ambiguity.

For a file you know is CP932, check both panes before taking hunks.

1. In a working comparison, check `:setlocal fileencoding?` in the **working pane**. If the text is misread as UTF-8, preserve any unsaved edits and use `:edit ++enc=cp932` on the clean file. Changing `fileencoding` alone would convert the displayed characters on write. Diffview never reloads the working file for you.
2. Run `:DiffviewIndexCP932` in the **unedited index pane**. This reinterprets the original bytes. It refuses an incompatible working pane, a BOM, Git-managed conversion or bytes that cannot round-trip through CP932.
3. Copy the intended hunks, then write the index pane to stage them.

The choice stays with the open index buffer. A cached diff that shares it reads the commit as CP932 too, even if you open that diff later. If the source is incompatible, switching tabs or reloading the source cannot repair a hunk already copied. Undo the pending index edits, check the source, run `:DiffviewIndexCP932` again and copy the hunk anew. Close the views for that file and reopen the diff to return to automatic detection.

A cached diff takes text from the commit, even when the working file is open elsewhere. The staged and unstaged entries can share an index buffer. You can restore an ASCII line in one entry and take a Japanese hunk in the other. If a partial result combines new non-ASCII text from different encodings, write the hunks separately. A refused write leaves your edits in the pane so you can undo the last transfer.

Edits to ASCII-only lines and deletions can keep the original encoding. Converting between UTF-8 and CP932 requires the complete text of the source pane. A full copy replaces earlier hunks, even when some lines match. It keeps its source encoding when you switch comparisons before writing, including when you only moved existing Japanese lines.

Undoing a later edit restores the source of the earlier hunk. If you undo the hunk itself and copy the same text from the other pane, Diffview checks the new copy against that pane. If the source changes before you write, check both panes and copy the intended text again.

If the edited text again matches the index, the index keeps its original encoding. To change only the encoding, BOM or final newline, review the working file and stage the whole file from the file panel. Also use the panel for mixed line endings, unsafe conversions and empty files shown as read-only placeholders.

A rejected hunk write leaves the index unchanged. Check the result with `git diff --cached -- <path>`.
