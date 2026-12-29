return {
  -- Set lualine as statusline
  'nvim-lualine/lualine.nvim',
  -- See `:help lualine.txt`
  dependencies = { 'nvim-tree/nvim-web-devicons' },
  config = function()
    -- Add vim visual multi statusline into lualine
    -- INFO: https://github.com/nvim-lualine/lualine.nvim/issues/951
    local function get_vim_visual_multi()
      local result = vim.fn['VMInfos']()
      -- local current = result.current
      -- local total = result.total
      local ratio = result.ratio
      local patterns = result.patterns
      -- local status = result.status
      return '%#St_InsertMode# '
        .. ' MULTI '
        .. '%#St_lspWarning#  '
        .. patterns[1]
        .. ' '
        .. '%#StText#'
        .. ' '
        .. ratio
    end

    -- Starting git on each buffer switch blocks Neovim for tens of milliseconds on Windows.
    -- Gitsigns includes unsaved edits. Above its 40,000-line limit we compare the saved file.
    local diff_source = require('features.statusline_diff').setup()

    require('lualine').setup({
      options = {
        icons_enabled = true,
        -- theme = 'onedark',
        component_separators = '|',
        section_separators = '',
      },
      sections = {
        lualine_a = {
          {
            'mode',
            fmt = function(mode)
              return vim.b['visual_multi'] and get_vim_visual_multi() or mode
            end,
          },
        },
        lualine_b = { 'branch', { 'diff', source = diff_source }, 'diagnostics' },
        lualine_x = {
          'encoding',
          {
            'fileformat',
            symbols = {
              unix = ' LF', -- e712
              dos = ' CRLF', -- e70f
              mac = ' CR', -- e711
            },
          },
          'filetype',
          -- https://github.com/Exafunction/codeium.vim/issues/100
        },
      },
    })
  end,
}
