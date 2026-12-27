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

    ---Without a source, lualine starts `git diff` on every buffer switch and save. Starting a
    ---program blocks Neovim, for tens of milliseconds on Windows. gitsigns already has the counts.
    ---It skips files over 40,000 lines, which therefore show none. Raising its max_file_length made
    ---typing in such files stall for up to a quarter of a second.
    ---https://github.com/nvim-lualine/lualine.nvim/wiki/Component-snippets#using-external-source-for-diff
    local function diff_source()
      local status = vim.b.gitsigns_status_dict
      return status
        and { added = status.added, modified = status.changed, removed = status.removed }
    end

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
