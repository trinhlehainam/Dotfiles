# Session restoration

Use `<leader>ws` to save a session, `<leader>wr` to restore one and `<leader>wa` to toggle automatic saving. Auto-session can also restore a saved session at startup.

Session restore disables swap for temporary placeholders used by special buffers such as Markdown Reader. Ordinary files use Neovim's normal swap handling. If another Neovim process has the file open, you may see `W325` without a prompt.

If you see a swap warning, check whether another editor owns the swap. If it does, save and close the file there before editing it here.

If the owner is gone, run `nvim -r "path/to/file"` and use `:noautocmd write recovered.txt` to save a separate copy without formatting it on save. Compare the copy with the original and merge the edits you want to keep. Remove the stale swap and retry the restore only after verifying the recovered edits. See `:help crash-recovery`.
