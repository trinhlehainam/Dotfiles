return {
  {
    --- https://github.com/romgrk/barbar.nvim
    'romgrk/barbar.nvim',
    dependencies = {
      'lewis6991/gitsigns.nvim', -- OPTIONAL: for git status
      'nvim-tree/nvim-web-devicons', -- OPTIONAL: for file icons
    },
    -- Return to a version range once a tag includes the BufModifiedSet guard for Neovim 0.13.
    commit = '337ecfadb8bf005050990bf2f624dc4fc828dabd',
    init = function()
      vim.g.barbar_auto_setup = false
    end,
    opts = {
      animation = false,
      auto_hide = true,
    },
    config = function(_, opts)
      require('barbar').setup(opts)
      if vim.fn.exists('##BufModifiedSet') ~= 0 then
        return
      end

      -- OptionSet temporarily makes the changed buffer current. Redraw once the visible buffer is current again.
      local handler = vim.api.nvim_get_autocmds({
        group = 'barbar_render',
        event = 'OptionSet',
        pattern = 'modified',
      })[1]
      if handler then
        vim.api.nvim_del_autocmd(handler.id)
        vim.api.nvim_create_autocmd(handler.event, {
          group = handler.group,
          pattern = handler.pattern,
          callback = vim.schedule_wrap(handler.callback),
        })
      end
    end,
    keys = {
      { 'b1', '<cmd>BufferGoto 1<CR>', desc = 'Go to [B]uffer 1' },
      { 'b2', '<cmd>BufferGoto 2<CR>', desc = 'Go to [B]uffer 2' },
      { 'b3', '<cmd>BufferGoto 3<CR>', desc = 'Go to [B]uffer 3' },
      { 'b4', '<cmd>BufferGoto 4<CR>', desc = 'Go to [B]uffer 4' },
      { 'b5', '<cmd>BufferGoto 5<CR>', desc = 'Go to [B]uffer 5' },
      { 'bj', '<cmd>BufferPrevious<CR>', desc = '[B]uffer Previous' },
      { 'bk', '<cmd>BufferNext<CR>', desc = '[B]uffer Next' },
      { 'bl', '<cmd>BufferLast<CR>', desc = '[B]uffer Last' },
      { 'bh', '<cmd>BufferFirst<CR>', desc = '[B]uffer First' },
      { 'bJ', '<cmd>BufferMovePrevious<CR>', desc = '[B]uffer Move Previous' },
      { 'bK', '<cmd>BufferMoveNext<CR>', desc = '[B]uffer Move Next' },
      { 'bH', '<cmd>BufferMoveStart<CR>', desc = '[B]uffer Move First' },
      { 'bc', '<cmd>BufferClose<CR>', desc = '[B]uffer Close' },
    },
  },
}
