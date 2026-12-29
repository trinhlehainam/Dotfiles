# Project settings

Copy the examples you need into your project. Review unfamiliar repositories before opening them. Project settings can run programs, including formatter, linter and debug commands.

| Project file | Purpose | Example |
| --- | --- | --- |
| `.vscode/settings.json` | File associations, per-language indentation, format on save and supported LSP settings | [Editor settings](examples/settings.json) |
| `.nvim/tooling.json` | Formatter and linter names, arguments and save behavior | [Tooling settings](examples/tooling.json) |
| `.vscode/launch.json` | Debug configurations | [Listen for Xdebug](examples/launch.json) |

Editor and tooling settings come from the nearest parent with `.git`, `.jj`, `.nvim` or `.vscode`. A nested project uses its own settings. Editor settings accept JSONC. Use standard JSON for the tooling and debug examples.

Neovim reuses the project root for up to one second and checks again when you open, create, rename or save a file. Run `:ProjectSettingsReload` to refresh all open buffers immediately.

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

An ASCII hunk keeps the index encoding. For example, `:%diffget` copies only differences. If the last difference is an ASCII line, it leaves the Japanese lines alone. Converting between UTF-8 and CP932 requires a complete text match with the source. When you combine hunks, the comparison that supplied the latest pending non-ASCII text must match. Switching views or moving an older hunk cannot turn a partial transfer into a full one.

A pending hunk keeps its source when you switch comparisons, even with undo disabled. If you remove a line and copy the same text from the other pane, the new copy uses that pane’s encoding. Text you type beside an ASCII-only pane keeps the CP932 index encoding. If you already copied a UTF-8 line and the working file then lost its Japanese text, undo the transfer and check the file before copying again.

Identical lines can have different encodings. The copy you keep matters.

- If the pane on screen contains a line you type, paste or duplicate, Diffview treats it as a transfer from that pane. It can refuse the write even if Git already has the same text.
- Otherwise, a whole line copied within the index keeps its source when pasted before switching or writing. Diffview uses the cut line or the copy nearest the pasted block. If two copies are equally close, it uses the one above the block.
- Moving a line with `:move` or correcting a typing slip preserves its source. A change such as indenting it uses the comparison on screen.
- Sorting rearranges text already in the index pane. A match with the pane beside it does not count as a new transfer. If all copies survive the sort, the latest transfer still counts.

For identical lines, `:sort n` and `:sort!` can produce the same text with the copies in opposite order. After a deletion or `:sort u`, Diffview checks which copies could still be pending. For example, if Git already has one copy and you keep one after sorting, you can add a fresh copy from the intended pane.

If the working pane supplied the latest pending Japanese line and matches the whole result, it can determine the encoding even when an older duplicate came from the commit. Reverse the order and the newer commit copy might still be present. To convert the index in that case, every possible last supplier must match the whole result. If the choice of copy could change the staged bytes, Diffview refuses the write and keeps your edits. Git’s `working-tree-encoding` is checked again when you write.

To recover, undo back to before the sort, remove the unwanted copies, then sort again. With undo disabled, delete all copies of the ambiguous line and copy it again from the intended pane. Check `git diff --cached` after writing.

If undo leaves the text unchanged, writing keeps the current index bytes. Returning to a previously staged version can restore its original encoding. If you undo a staged deletion and edit further, the restored line keeps the index encoding when it still matches. Otherwise the line follows the comparison visible when you restored it, even after another undo in a different view. Git conversion rules still apply.

Staging the last working hunk can close the index buffer. Let the file panel refresh before editing again. To restore a deleted line, open the staged entry, copy the hunk from the commit pane and write the index pane.

If Diffview reports that a source changed after you copied from it, undo the pending changes, check the source and copy the intended text again.

Reloading the index pane with `:edit` or `:edit!` empties it, and Diffview refuses to stage it. Run `:bwipeout!` in that pane, then press `<CR>` on the file in the file panel. Git’s index is unchanged, but edits you had not written are lost.

If new hunks need different encodings, keep only the first hunk to stage it. Undo the last transfer or remove it manually if undo is disabled. A second write can still fail if it would convert part of the file. To stage both, combine the intended text in the working file, save it in one encoding, review the full diff and stage the file from the file panel.

If the edited text again matches the index, the index keeps its original encoding. To change only the encoding, BOM or final newline, review the working file and stage the whole file from the file panel. Also use the panel for mixed line endings, unsafe conversions and empty files shown as read-only placeholders.

The encoding checks run before Git changes the index. If Diffview reports a buffer error during a refresh, the write may already have succeeded. Before retrying, check `git diff --cached -- <path>`.
