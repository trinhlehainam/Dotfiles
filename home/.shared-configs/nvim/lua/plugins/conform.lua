return { -- Formatter
  --- TODO: https://github.com/stevearc/conform.nvim/blob/master/doc/recipes.md
  'stevearc/conform.nvim',
  event = { 'BufWritePre' },
  cmd = 'ConformInfo',
  config = function()
    require('configs.plugins.conform')
  end,
}
