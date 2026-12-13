-- https://github.com/rmagatti/auto-session
return {
  'rmagatti/auto-session',
  lazy = false,
  init = function()
    -- :mksession names special-buffer placeholders with :file before restoring their options.
    -- BufFilePre still sees an empty name, so matching a Reader URI here cannot work.
    -- auto_session_spec.lua covers this internal flag. A failed restore can leave g:SessionLoad set.
    vim.api.nvim_create_autocmd('BufFilePre', {
      group = vim.api.nvim_create_augroup('auto-session-placeholders', { clear = true }),
      callback = function(event)
        local restoring = require('auto-session').restore_in_progress
        if restoring and vim.api.nvim_buf_get_name(event.buf) == '' then
          vim.bo[event.buf].swapfile = false
        end
      end,
    })
  end,
  keys = {
    { '<leader>wr', '<cmd>AutoSession search<CR>', desc = 'Session: search' },
    { '<leader>ws', '<cmd>AutoSession save<CR>', desc = 'Session: save' },
    { '<leader>wa', '<cmd>AutoSession toggle<CR>', desc = 'Session: Toggle autosave' },
  },

  ---enables autocomplete for opts
  ---@module "auto-session"
  ---@type AutoSession.Config
  opts = {
    suppressed_dirs = { '~/', '~/Projects', '~/Downloads', '/' },
    session_lens = {
      picker = 'snacks',
      mappings = {
        delete_session = { 'i', '<C-d>' },
        alternate_session = { 'i', '<C-s>' },
        copy_session = { 'i', '<C-y>' },
      },
    },
  },
}
