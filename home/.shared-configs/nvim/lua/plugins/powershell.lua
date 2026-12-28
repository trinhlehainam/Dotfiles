return {
  'TheLeoP/powershell.nvim',
  -- Load through the language installer once the Editor Services bundle exists.
  lazy = true,
  dependencies = { 'mason-org/mason.nvim' },
  config = function()
    require('powershell').setup(require('configs.lsp.powershell').editor_services)
  end,
}
