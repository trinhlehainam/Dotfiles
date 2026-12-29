return { -- Formatter
  --- TODO: https://github.com/stevearc/conform.nvim/blob/master/doc/recipes.md
  'stevearc/conform.nvim',
  event = { 'BufWritePre' },
  cmd = 'ConformInfo',
  config = function()
    -- Lazy replays the first write for Conform before the project group's
    -- BufWritePre handler can clear the root cached when the file was opened.
    require('configs.project.json').forget_roots()
    require('configs.plugins.conform')
  end,
}
