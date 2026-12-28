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

Git stores text as UTF-8 when `working-tree-encoding` is set. If the attribute takes effect while the index still contains CP932, Diffview refuses a partial write that would leave CP932 bytes in Git. The edits stay in the index pane. Review the complete working file and stage it from the file panel to let Git convert it.

Without Git conversion, Diffview reads staged text as UTF-8 if it is valid in both UTF-8 and CP932 (Windows Shift-JIS). The same bytes can mean `¢` in one encoding and `ﾂ｢` in the other. Matching the working file cannot resolve that ambiguity.

For a file you know is CP932, check both panes before taking hunks.

1. In a working comparison, check `:setlocal fileencoding?` in the **working pane**. If the text is misread as UTF-8, preserve any unsaved edits and use `:edit ++enc=cp932` on the clean file. Changing `fileencoding` alone would convert the displayed characters on write. Diffview never reloads the working file for you.
2. Run `:DiffviewIndexCP932` in the **unedited index pane**. This clears the undo history and reinterprets the original bytes. It refuses an incompatible working pane, a BOM, Git-managed conversion or bytes that cannot round-trip through CP932.
3. Copy the intended hunks, then write the index pane to stage them.

The choice stays with the open index buffer. A cached diff that shares it reads the commit as CP932 too, even if you open that diff later. If the source is incompatible, switching tabs or reloading the source cannot repair a hunk already copied. Undo the pending index edits, check the source, run `:DiffviewIndexCP932` again and copy the hunk anew. Close the views for that file and reopen the diff to return to automatic detection.

A cached diff takes text from the commit, even when the working file is open elsewhere. The staged and unstaged entries can share an index buffer. You can restore an ASCII line in one entry and take a Japanese hunk in the other.

An ASCII hunk keeps the index encoding even if the result now looks identical to the other pane. `:%diffget` only copies differences. If the last difference is an ASCII line, the command leaves the Japanese lines alone. A complete replacement can take the source encoding, including when it moves existing lines. Diffview requires a full text match before converting between UTF-8 and CP932.

A pending hunk keeps its source when you switch comparisons, even with undo disabled. If you remove a line and copy the same text from the other pane, the new copy uses that pane’s encoding. The same applies if you paste or type the line again yourself while that pane contains it. With two identical copies, the one you keep determines the encoding. A duplicate of a line Git already has keeps the index encoding unless the pane on screen also contains that text. If it does, the duplicate counts as a copy from that pane, and Diffview refuses it if the encodings differ.

A line keeps its source when you sort it, move it with `:move` or correct a typing slip on it. A whole line you cut or copy in the index pane also keeps its source if you paste it before switching or writing and the pane on screen does not contain it. Any other change to a line, such as indenting it, gives it the encoding of the comparison on screen.

If undo leaves the text unchanged, writing keeps the current index bytes. Undoing a deletion restores the line’s encoding even if an earlier edit moved it. After a write, this only works if undo returns to text that was staged before. Otherwise the line counts as new text from the comparison on screen when you undo. Undoing a complete conversion also restores the original encoding of the remaining lines. Deleting the line again starts a new change, even if the text looks identical. If Git starts requiring UTF-8 while the index still contains CP932, undo follows the same whole-file conversion rule as a new edit.

Staging the last working hunk can close the index buffer. Let the file panel refresh before editing again. To restore a deleted line, open the staged entry, copy the hunk from the commit pane and write the index pane.

If Diffview reports that a source changed after you copied from it, undo the pending changes, check the source and copy the intended text again.

Reloading the index pane with `:edit` or `:edit!` empties it, and Diffview refuses to stage it. Run `:bwipeout!` in that pane, then press `<CR>` on the file in the file panel. Git’s index is unchanged, but edits you had not written are lost.

If new hunks need different encodings, keep only the first hunk to stage it. Undo the last transfer or remove it manually if undo is disabled. A second write can still fail if it would convert part of the file. To stage both, combine the intended text in the working file, save it in one encoding, review the full diff and stage the file from the file panel.

If the edited text again matches the index, the index keeps its original encoding. To change only the encoding, BOM or final newline, review the working file and stage the whole file from the file panel. Also use the panel for mixed line endings, unsafe conversions and empty files shown as read-only placeholders.

The encoding checks run before Git changes the index. If Diffview reports a buffer error during a refresh, the write may already have succeeded. Before retrying, check `git diff --cached -- <path>`.
