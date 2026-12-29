vim.g.have_nerd_font = true

-- Reduce hit-enter prompts during startup.
vim.o.cmdheight = 2

vim.o.number = true
vim.o.relativenumber = true

vim.o.mouse = 'a'

-- Don't show the mode, since it's already in the status line
vim.o.showmode = false

-- Defer clipboard setup to avoid slowing startup.
vim.schedule(function()
  vim.o.clipboard = 'unnamedplus'
end)

vim.o.tabstop = 2
vim.o.shiftwidth = 2
vim.o.softtabstop = 2
vim.o.expandtab = false
vim.o.smartindent = true

vim.o.breakindent = true

vim.o.undofile = true

-- Hashing a large log on every open and save can take seconds. Scope the
-- exception to logs already over 10 MiB at open. :setlocal undofile opts back in.
vim.api.nvim_create_autocmd('BufReadPre', {
  group = vim.api.nvim_create_augroup('dotfiles-undofile-limit', { clear = true }),
  pattern = '*.log',
  callback = function(args)
    local buf = args.buf
    if not vim.bo[buf].undofile or vim.b[buf].undofile_excluded then
      return
    end
    if vim.fn.getfsize(args.match) <= 10 * 1024 * 1024 then
      return
    end

    -- Even disabling 'undofile' can load history matching the empty buffer
    -- before the read. Keep it from picking up undo entries for unrelated text.
    local undodir = vim.go.undodir
    vim.go.undodir = ''
    local ok, err = pcall(function()
      vim.bo[buf].undofile = false
    end)
    vim.go.undodir = undodir
    if not ok then
      error(err, 0)
    end
    vim.b[buf].undofile_excluded = true
  end,
})

-- Pick up agent edits when returning to an unmodified file. Keep local edits intact.
vim.o.autoread = true
vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter' }, {
  group = vim.api.nvim_create_augroup('dotfiles-checktime', { clear = true }),
  callback = function(args)
    if
      vim.fn.mode() == 'n'
      and vim.fn.getcmdwintype() == ''
      and vim.bo[args.buf].buftype == ''
      and not vim.bo[args.buf].modified
    then
      vim.cmd.checktime({ args = { tostring(args.buf) } })
    end
  end,
})

-- Neovim 0.13 sees external writes at once, and its reload prompt can take a key you are
-- typing as "Load File". Keep unsaved edits; :write still asks before overwriting the file.
vim.api.nvim_create_autocmd('FileChangedShell', {
  group = vim.api.nvim_create_augroup('dotfiles-keep-local-edits', { clear = true }),
  callback = function(args)
    if vim.v.fcs_reason ~= 'conflict' then
      vim.v.fcs_choice = 'ask'
      return
    end
    vim.v.fcs_choice = ''
    vim.notify(
      ('%s changed on disk. Your unsaved edits were kept.'):format(vim.fs.basename(args.file)),
      vim.log.levels.WARN
    )
  end,
})

-- Prefer UTF-8, but still detect Japanese legacy encodings when needed.
-- Keep cp932/sjis before latin1 so Japanese bytes are not misdetected as latin1.
vim.opt.fileencodings = { 'ucs-bom', 'utf-8', 'cp932', 'sjis', 'default', 'latin1' }

-- Match case when the search contains capitals or explicitly uses \C.
vim.o.ignorecase = true
vim.o.smartcase = true

vim.o.signcolumn = 'yes'

vim.o.updatetime = 250

vim.o.timeoutlen = 300

vim.o.splitright = true
vim.o.splitbelow = true

vim.o.list = true
vim.opt.listchars = { tab = '» ', trail = '·', nbsp = '␣' }

vim.o.inccommand = 'split'

vim.o.cursorline = true

vim.o.scrolloff = 10

vim.o.confirm = true

vim.o.wrap = false

vim.o.colorcolumn = '80'

-- Project-local config is JSON-only; do not execute local Lua or Ex files.
vim.o.exrc = false

vim.o.spelllang = 'en_us'
vim.o.spell = false

vim.api.nvim_create_autocmd('TextYankPost', {
  desc = 'Highlight when yanking (copying) text',
  group = vim.api.nvim_create_augroup('kickstart-highlight-yank', { clear = true }),
  callback = function()
    -- hl_op replaces on_yank in Neovim 0.13.
    local highlight = vim.hl.hl_op or vim.hl.on_yank
    highlight()
  end,
})
