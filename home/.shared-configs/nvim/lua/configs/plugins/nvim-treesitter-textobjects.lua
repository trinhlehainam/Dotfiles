-- ============================================================================
-- TREESITTER TEXTOBJECTS
-- ============================================================================
-- Syntax-aware text objects and motions using treesitter queries.
--
-- KEYMAPS SUMMARY:
-- ┌─────────────────────────────────────────────────────────────────────────┐
-- │ SELECT (x,o)   │ af/if=func  ac/ic=class  ai/ii=if  ao/io=loop  as=scope │
-- │ SWAP (n)       │ <A-l>=swap right  <A-h>=swap left                        │
-- │ GOTO (n,x,o)   │ ]f/[f=func  ]]/[[=class  ]i/[i=if  ]o/[o=loop           │
-- │ REPEAT (n,x,o) │ ;=forward  ,=backward  f/F/t/T=enhanced find           │
-- └─────────────────────────────────────────────────────────────────────────┘
-- ============================================================================

local ok, textobjects = pcall(require, 'nvim-treesitter-textobjects')
if not ok then
  require('utils.log').warn('nvim-treesitter-textobjects not found')
  return
end

-- ── Setup ───────────────────────────────────────────────────────────────────

textobjects.setup({
  select = {
    lookahead = true, -- Jump forward to textobj (like targets.vim)
    selection_modes = {
      ['@parameter.outer'] = 'v', -- charwise
      ['@function.outer'] = 'V', -- linewise
    },
    include_surrounding_whitespace = false,
  },
  move = {
    set_jumps = true, -- Add to jumplist
  },
})

-- ============================================================================
-- SELECT TEXT OBJECTS (visual/operator-pending modes)
-- ============================================================================

local select = require('nvim-treesitter-textobjects.select')

local selections = {
  { 'af', '@function.outer', 'textobjects', 'Select outer function' },
  { 'if', '@function.inner', 'textobjects', 'Select inner function' },
  { 'ac', '@class.outer', 'textobjects', 'Select outer class' },
  { 'ic', '@class.inner', 'textobjects', 'Select inner class' },
  { 'ai', '@conditional.outer', 'textobjects', 'Select outer conditional' },
  { 'ii', '@conditional.inner', 'textobjects', 'Select inner conditional' },
  { 'ao', '@loop.outer', 'textobjects', 'Select outer loop' },
  { 'io', '@loop.inner', 'textobjects', 'Select inner loop' },
  { 'as', '@local.scope', 'locals', 'Select scope' },
}
for _, mapping in ipairs(selections) do
  local lhs, query, group, desc = unpack(mapping)
  vim.keymap.set({ 'x', 'o' }, lhs, function()
    select.select_textobject(query, group)
  end, { desc = desc })
end

-- ============================================================================
-- SWAP PARAMETERS (normal mode)
-- ============================================================================

local swap = require('nvim-treesitter-textobjects.swap')

-- Swap arguments horizontally (complements <A-j>/<A-k> line movement)
for _, mapping in ipairs({
  { '<A-l>', 'swap_next', 'Swap argument right' },
  { '<A-h>', 'swap_previous', 'Swap argument left' },
}) do
  local lhs, method, desc = unpack(mapping)
  vim.keymap.set('n', lhs, function()
    swap[method]('@parameter.inner')
  end, { desc = desc })
end

-- ============================================================================
-- GOTO MOTIONS (normal/visual/operator-pending modes)
-- ============================================================================

local move = require('nvim-treesitter-textobjects.move')

local motions = {
  { ']f', 'goto_next_start', '@function.outer', 'textobjects', 'Next function start' },
  { '[f', 'goto_previous_start', '@function.outer', 'textobjects', 'Prev function start' },
  { ']F', 'goto_next_end', '@function.outer', 'textobjects', 'Next function end' },
  { '[F', 'goto_previous_end', '@function.outer', 'textobjects', 'Prev function end' },

  -- Override Vim's section motions, keeping the distinct class end keys.
  { ']]', 'goto_next_start', '@class.outer', 'textobjects', 'Next class start' },
  { '[[', 'goto_previous_start', '@class.outer', 'textobjects', 'Prev class start' },
  { '][', 'goto_next_end', '@class.outer', 'textobjects', 'Next class end' },
  { '[]', 'goto_previous_end', '@class.outer', 'textobjects', 'Prev class end' },

  { ']o', 'goto_next_start', '@loop.outer', 'textobjects', 'Next loop start' },
  { '[o', 'goto_previous_start', '@loop.outer', 'textobjects', 'Prev loop start' },
  { ']O', 'goto_next_end', '@loop.outer', 'textobjects', 'Next loop end' },
  { '[O', 'goto_previous_end', '@loop.outer', 'textobjects', 'Prev loop end' },

  -- ]i/[i leave ]d/[d to LSP diagnostics.
  { ']i', 'goto_next_start', '@conditional.outer', 'textobjects', 'Next conditional start' },
  { '[i', 'goto_previous_start', '@conditional.outer', 'textobjects', 'Prev conditional start' },
  { ']I', 'goto_next_end', '@conditional.outer', 'textobjects', 'Next conditional end' },
  { '[I', 'goto_previous_end', '@conditional.outer', 'textobjects', 'Prev conditional end' },

  -- ]S/[S leave ]s/[s to Vim spell navigation.
  { ']S', 'goto_next_start', '@local.scope', 'locals', 'Next scope' },
  { '[S', 'goto_previous_start', '@local.scope', 'locals', 'Prev scope' },

  { ']z', 'goto_next_start', '@fold', 'folds', 'Next fold' },
  { '[z', 'goto_previous_start', '@fold', 'folds', 'Prev fold' },
}
for _, mapping in ipairs(motions) do
  local lhs, method, query, group, desc = unpack(mapping)
  vim.keymap.set({ 'n', 'x', 'o' }, lhs, function()
    move[method](query, group)
  end, { desc = desc })
end

-- g:no_plugin_maps also stops matchit from mapping %. Use it only to jump between keywords and
-- tags. The built-in % is better at brackets, because it skips quoted ones in every filetype.
vim.keymap.set('n', '%', function()
  local count = vim.v.count
  if count == 0 then
    local view, from = vim.fn.winsaveview(), vim.api.nvim_win_get_cursor(0)
    vim.fn['matchit#Match_wrapper']('', 1, 'n')
    local to = vim.api.nvim_win_get_cursor(0)
    local char = vim.api.nvim_get_current_line():sub(to[2] + 1, to[2] + 1)
    if not vim.deep_equal(from, to) and not vim.bo.matchpairs:find(char, 1, true) then
      return
    end
    vim.fn.winrestview(view)
  end
  local keys = (count > 0 and count or '') .. '%'
  if vim.fn.mode(1):find('^ni') then
    -- After Ctrl-O, queued keys would be inserted as text when Insert mode resumes.
    vim.cmd.normal({ args = { keys }, bang = true })
  else
    -- As if typed, so a failed jump still stops a running macro. :normal would hide it.
    vim.api.nvim_feedkeys(keys, 'ni', false)
  end
end, { desc = 'Jump to the matching bracket, keyword or tag' })

-- ============================================================================
-- REPEATABLE MOTIONS
-- ============================================================================
-- Makes all treesitter motions repeatable with ; and ,
-- Also enhances builtin f/F/t/T to be repeatable

local repeatable_move = require('nvim-treesitter-textobjects.repeatable_move')

-- ; always goes forward, , always goes backward
vim.keymap.set(
  { 'n', 'x', 'o' },
  ';',
  repeatable_move.repeat_last_move_next,
  { desc = 'Repeat move forward' }
)
vim.keymap.set(
  { 'n', 'x', 'o' },
  ',',
  repeatable_move.repeat_last_move_previous,
  { desc = 'Repeat move backward' }
)

-- Make builtin f/F/t/T repeatable with ; and ,
vim.keymap.set(
  { 'n', 'x', 'o' },
  'f',
  repeatable_move.builtin_f_expr,
  { expr = true, desc = 'Find char forward' }
)
vim.keymap.set(
  { 'n', 'x', 'o' },
  'F',
  repeatable_move.builtin_F_expr,
  { expr = true, desc = 'Find char backward' }
)
vim.keymap.set(
  { 'n', 'x', 'o' },
  't',
  repeatable_move.builtin_t_expr,
  { expr = true, desc = 'Till char forward' }
)
vim.keymap.set(
  { 'n', 'x', 'o' },
  'T',
  repeatable_move.builtin_T_expr,
  { expr = true, desc = 'Till char backward' }
)
