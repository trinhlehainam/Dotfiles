# Session restoration

Use `<leader>ws` to save a session, `<leader>wr` to restore one and `<leader>wa` to toggle automatic saving. Auto-session can also restore a saved session at startup.

When Neovim reads or reloads a `*.log` file larger than 10 MiB, it skips persistent undo. You can still undo edits made since the log was last loaded. To load saved history and keep new edits across sessions, run `:setlocal undofile` before editing each time you reopen the log. Saving a log that grew past the limit does not turn off persistent undo. Other filenames keep their usual behavior.

Markdown tables wrap in the source buffer with [render-markdown.nvim v8.14.0](https://github.com/MeanderingProgrammer/render-markdown.nvim/releases/tag/v8.14.0) or later. If an older session opens an empty Reader placeholder, close it with `:bdelete`, reopen the original Markdown file and save the session with `<leader>ws`.

Session restore disables swap for temporary placeholders used by special buffers. Ordinary files use Neovim's normal swap handling. If another Neovim process has the file open, you may see `W325` without a prompt.

If you see a swap warning, check whether another editor owns the swap. If it does, save and close the file there before editing it here.

If the owner is gone, run `nvim -r "path/to/file"` and use `:noautocmd write recovered.txt` to save a separate copy without formatting it on save. Compare the copy with the original and merge the edits you want to keep. Remove the stale swap and retry the restore only after verifying the recovered edits. See `:help crash-recovery`.
