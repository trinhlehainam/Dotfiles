return {
  'WhoIsSethDaniel/mason-tool-installer.nvim',
  dependencies = { 'mason-org/mason.nvim' },
  cmd = {
    'MasonToolsInstall',
    'MasonToolsInstallSync',
    'MasonToolsUpdate',
    'MasonToolsUpdateSync',
    'MasonToolsClean',
  },
  main = 'mason-tool-installer',
  opts = function()
    return {
      ensure_installed = require('configs.lsp').tools,
      -- Normal editing installs on demand.
      run_on_start = false,
      -- The registry already uses Mason package names.
      integrations = {
        ['mason-lspconfig'] = false,
        ['mason-null-ls'] = false,
        ['mason-nvim-dap'] = false,
      },
    }
  end,
}
