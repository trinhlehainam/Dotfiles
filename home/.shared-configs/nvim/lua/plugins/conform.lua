return { -- Formatter
  --- TODO: https://github.com/stevearc/conform.nvim/blob/master/doc/recipes.md
  'stevearc/conform.nvim',
  event = { 'BufWritePre' },
  init = function()
    require('features.prettierd').setup()
  end,
  config = function()
    require('configs.plugins.conform')
  end,
}
