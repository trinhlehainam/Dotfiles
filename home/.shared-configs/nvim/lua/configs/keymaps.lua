-- Set the leaders before loading any plugins.
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

local opts = {}
opts.nore = { noremap = true, silent = true } -- Non-recursive, silent mappings

vim.keymap.set({ 'n', 'v' }, '<Space>', '<Nop>', { silent = true })

-- Move by display lines unless a count selects physical lines.
vim.keymap.set('n', 'k', "v:count == 0 ? 'gk' : 'k'", { expr = true, silent = true })
vim.keymap.set('n', 'j', "v:count == 0 ? 'gj' : 'j'", { expr = true, silent = true })

-- Yank through the last nonblank character.
vim.keymap.set('n', 'Y', 'yg_', opts.nore)

-- Leave s and S available in minimal mode.
if not vim.g.dotfiles_minimal then
  vim.keymap.set('n', 's', '', opts.nore)
  vim.keymap.set('n', 'S', '', opts.nore)
end

vim.keymap.set('i', 'jk', '<Esc>', opts.nore)

-- Jump to a matching delimiter without leaving insert mode.
-- Example: te|xt(some) becomes text(|some).
vim.keymap.set('i', '<C-e>', function()
  -- Ctrl-O starts at the insertion column. If the previous character is
  -- already a delimiter, jumping again would skip to the next one.
  local before = vim.api.nvim_get_current_line():sub(1, vim.fn.col('.') - 1)
  for delimiter in vim.bo.matchpairs:gmatch('[^,:]+') do
    if vim.endswith(before, delimiter) then
      return ''
    end
  end
  return '<C-o>%<C-o>%<Right>'
end, { expr = true, silent = true })

-- Prefer smart-splits for terminal navigation when available.
local function set_terminal_keymaps()
  -- Buffer-local options for terminal keymaps
  local terminal_opts = { buffer = 0 }

  -- Quick escape from terminal mode using 'jk' (matches insert mode escape)
  vim.keymap.set('t', 'jk', [[<C-\><C-n>]], terminal_opts)

  local ok, smart_splits = pcall(require, 'smart-splits')
  if not ok then
    -- Fallback: Standard Vim window navigation
    -- Exit terminal mode, then use standard window movement commands
    vim.keymap.set('t', '<C-h>', [[<C-\><C-n><C-w>h]], terminal_opts)
    vim.keymap.set('t', '<C-j>', [[<C-\><C-n><C-w>j]], terminal_opts)
    vim.keymap.set('t', '<C-k>', [[<C-\><C-n><C-w>k]], terminal_opts)
    vim.keymap.set('t', '<C-l>', [[<C-\><C-n><C-w>l]], terminal_opts)
  else
    -- `smart-splits` active: use its cursor movers.
    -- If you've enabled tmux integration in smart-splits, these can also cross
    -- tmux pane boundaries; otherwise they behave like split navigation.
    vim.keymap.set('t', '<C-h>', smart_splits.move_cursor_left, terminal_opts)
    vim.keymap.set('t', '<C-j>', smart_splits.move_cursor_down, terminal_opts)
    vim.keymap.set('t', '<C-k>', smart_splits.move_cursor_up, terminal_opts)
    vim.keymap.set('t', '<C-l>', smart_splits.move_cursor_right, terminal_opts)
  end
end

-- Set buffer-local maps for built-in and plugin terminals.
vim.api.nvim_create_autocmd('TermOpen', {
  pattern = 'term://*',
  callback = set_terminal_keymaps,
  desc = 'Set terminal navigation keymaps',
})

-- Tab navigation.
vim.keymap.set('n', 'tn', ':tabnew<CR>', opts.nore) -- Create new tab
vim.keymap.set('n', 'tk', ':tabnext<CR>', opts.nore) -- Go to next tab
vim.keymap.set('n', 'tj', ':tabprevious<CR>', opts.nore) -- Go to previous tab
vim.keymap.set('n', 'tc', ':tabclose<CR>', opts.nore) -- Close current tab
vim.keymap.set('n', 'th', ':tabfirst<CR>', opts.nore) -- Go to first tab
vim.keymap.set('n', 'tl', ':tablast<CR>', opts.nore) -- Go to last tab

-- Use Ctrl-C as Escape so it does not send SIGINT.
vim.keymap.set('n', '<C-c>', '<Esc>', opts.nore)

-- Visual paste preserves the register by discarding the replaced text.
vim.keymap.set('x', '<leader>p', 'P', opts.nore)

-- System clipboard mappings require a clipboard provider.
vim.keymap.set('n', '<C-y>', '"+y', opts.nore) -- Copy to system clipboard (normal)
vim.keymap.set('v', '<C-y>', '"+y', opts.nore) -- Copy to system clipboard (visual)
vim.keymap.set('n', '<C-p>', '"+p', opts.nore) -- Paste from system clipboard (normal)
vim.keymap.set('i', '<C-p>', '<Esc>"+pa', opts.nore) -- Paste from system clipboard (insert)

vim.keymap.set('n', '<leader>yp', function()
  local bufnr = vim.api.nvim_get_current_buf()
  local buffer_utils = require('utils.buffer')

  if not buffer_utils.is_regular(bufnr) then
    vim.notify('No file path available.', vim.log.levels.WARN)
    return
  end

  require('utils.copy_path').select(buffer_utils.name(bufnr))
end, { desc = '[Y]ank file [P]ath' })

vim.keymap.set('i', '<A-h>', '<Left>', opts.nore) -- Move one character left
vim.keymap.set('i', '<A-l>', '<Right>', opts.nore) -- Move one character right

vim.keymap.set('n', 'n', 'nzzzv', opts.nore) -- Next search match (centered)
vim.keymap.set('n', 'N', 'Nzzzv', opts.nore) -- Previous search match (centered)

vim.keymap.set('n', 'J', "'mm' . v:count1 . 'J`m'", { expr = true }) -- Join lines, preserve cursor position
vim.keymap.set('n', 'gJ', "'mm' . v:count1 . 'gJ`m'", { expr = true }) -- Join lines without space, preserve cursor

-- Center the screen after scrolling by half a page.
vim.keymap.set('n', '<C-u>', '<C-u>zz', opts.nore) -- Scroll up half page (centered)
vim.keymap.set('n', '<C-d>', '<C-d>zz', opts.nore) -- Scroll down half page (centered)

-- Break the insert-mode undo sequence at punctuation.
vim.keymap.set('i', ',', ',<C-g>u', opts.nore) -- Comma creates undo break point
vim.keymap.set('i', '.', '.<C-g>u', opts.nore) -- Period creates undo break point
vim.keymap.set('i', '!', '!<C-g>u', opts.nore) -- Exclamation creates undo break point
vim.keymap.set('i', '?', '?<C-g>u', opts.nore) -- Question mark creates undo break point
vim.keymap.set('i', ':', ':<C-g>u', opts.nore) -- Colon creates undo break point
vim.keymap.set('i', ';', ';<C-g>u', opts.nore) -- Semicolon creates undo break point

-- Undo without leaving insert mode.
vim.keymap.set('i', '<A-u>', '<Esc>ua', opts.nore)

-- Move lines and reindent with ==.
vim.keymap.set('i', '<A-k>', '<Esc>:m.-2<CR>==a', opts.nore) -- Move line up (insert mode)
vim.keymap.set('i', '<A-j>', '<Esc>:m.+1<CR>==a', opts.nore) -- Move line down (insert mode)
vim.keymap.set('n', '<A-k>', ':m.-2<CR>==', opts.nore) -- Move line up (normal mode)
vim.keymap.set('n', '<A-j>', ':m.+1<CR>==', opts.nore) -- Move line down (normal mode)
vim.keymap.set('v', '<A-k>', ":m '<-2<CR>gv=gv", opts.nore) -- Move selection up (visual mode)
vim.keymap.set('v', '<A-j>', ":m '>+1<CR>gv=gv", opts.nore) -- Move selection down (visual mode)

-- Keep the selection. Reindenting with = here would undo the shift.
vim.keymap.set('v', '>', '>gv', opts.nore) -- Indent right and maintain selection
vim.keymap.set('v', '<', '<gv', opts.nore) -- Indent left and maintain selection

vim.keymap.set('n', '<leader>ts', function()
  vim.o.spell = not vim.o.spell
end, { noremap = true, silent = true, desc = 'Toggle spell check' })
