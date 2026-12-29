-- https://github.com/rmagatti/auto-session
return {
  'rmagatti/auto-session',
  lazy = false,
  init = function()
    -- :mksession names special-buffer placeholders with :file before restoring their options.
    -- BufFilePre still sees an empty name, so we cannot filter by URI scheme here.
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
    -- scope.nvim unlists other tabs' buffers, so save its per-tab lists with the session.
    save_extra_data = function()
      require('scope.core').revalidate()
      return require('scope.session').serialize_state()
    end,
    restore_extra_data = function(_, data)
      -- An error here makes auto-session stop saving, so report it instead.
      local ok, err = pcall(function()
        -- scope.nvim passes names to :badd, which fails on # and %. It skips buffers that exist.
        for _, names in pairs(vim.json.decode(data).cache) do
          for _, name in ipairs(names) do
            if name ~= '' then
              vim.fn.bufadd(name)
            end
          end
        end
        require('scope.session').deserialize_state(data)
      end)
      if not ok then
        require('utils.log').warn('Buffers of other tabs were not restored: ' .. err)
      end
    end,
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
