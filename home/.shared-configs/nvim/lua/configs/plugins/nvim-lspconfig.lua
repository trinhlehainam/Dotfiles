vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('kickstart-lsp-attach', { clear = true }),
  callback = function(event)
    local map = function(keys, func, desc, mode)
      mode = mode or 'n'
      vim.keymap.set(mode, keys, func, { buffer = event.buf, desc = 'LSP: ' .. desc })
    end

    map('grr', function()
      Snacks.picker.lsp_references()
    end, '[G]oto [R]eferences')

    map('gri', function()
      Snacks.picker.lsp_implementations()
    end, '[G]oto [I]mplementation')

    map('grd', function()
      Snacks.picker.lsp_definitions()
    end, '[G]oto [D]efinition')

    map('grD', vim.lsp.buf.declaration, '[G]oto [D]eclaration')

    map('gO', function()
      Snacks.picker.lsp_symbols()
    end, 'Open Document Symbols')

    map('gW', function()
      Snacks.picker.lsp_workspace_symbols()
    end, 'Open Workspace Symbols')

    map('grt', function()
      Snacks.picker.lsp_type_definitions()
    end, '[G]oto [T]ype Definition')

    local client = vim.lsp.get_client_by_id(event.data.client_id)
    -- vim-illuminate owns document highlighting and reference navigation.

    if
      client
      and client:supports_method(vim.lsp.protocol.Methods.textDocument_inlayHint, event.buf)
    then
      map('<leader>th', function()
        local filter = { bufnr = event.buf }
        vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled(filter), filter)
      end, '[T]oggle Inlay [H]ints')
    end
  end,
})

-- Git views disable CodeLens per buffer.
vim.lsp.codelens.enable(true)

vim.diagnostic.config({
  update_in_insert = false,
  severity_sort = true,
  float = { border = 'rounded', source = 'if_many' },
  underline = { severity = vim.diagnostic.severity.ERROR },
  signs = vim.g.have_nerd_font and {
    text = {
      [vim.diagnostic.severity.ERROR] = '󰅚 ',
      [vim.diagnostic.severity.WARN] = '󰀪 ',
      [vim.diagnostic.severity.INFO] = '󰋽 ',
      [vim.diagnostic.severity.HINT] = '󰌶 ',
    },
  } or {},
  virtual_text = false,
  virtual_lines = {
    current_line = true,
  },
  jump = {
    on_jump = function(_, bufnr)
      vim.diagnostic.open_float({ bufnr = bufnr, scope = 'cursor', focus = false })
    end,
  },
})

vim.keymap.set('n', 'gK', function()
  local new_config = not vim.diagnostic.config().virtual_lines
  vim.diagnostic.config({ virtual_lines = new_config })
end, { desc = 'Toggle diagnostic virtual_lines' })

vim.keymap.set('n', 'gk', function()
  local current = vim.diagnostic.config().virtual_lines
  if not current then
    vim.notify('diagnostic virtual_lines is disabled (toggle with gK)', vim.log.levels.WARN)
    return
  end

  local current_line = type(current) == 'table' and current.current_line or false
  vim.diagnostic.config({ virtual_lines = { current_line = not current_line } })
end, { desc = 'Toggle diagnostic virtual_lines current_line' })

vim.keymap.set(
  'n',
  '<leader>e',
  vim.diagnostic.open_float,
  { desc = 'Open floating diagnostic message' }
)

local project_settings = require('configs.project.vscode_settings')
local project_hooks = {
  on_init = project_settings.apply_lsp_settings,
  on_exit = project_settings.restore_lsp_settings,
}

vim.lsp.config('*', project_hooks)

for name, config in vim.spairs(require('configs.lsp').servers) do
  vim.lsp.config(name, config)

  -- Server hooks replace the wildcard hooks. Run the project hooks first, so
  -- server on_init hooks see the project settings.
  -- Each read of vim.lsp.config[name] searches runtimepath again, so read it once.
  local resolved = vim.lsp.config[name]
  for hook, project_hook in pairs(project_hooks) do
    local server_hook = resolved[hook]
    if server_hook ~= project_hook then
      local callbacks = { project_hook }
      vim.list_extend(callbacks, type(server_hook) == 'table' and server_hook or { server_hook })
      vim.lsp.config(name, { [hook] = callbacks })
    end
  end
end

-- Configure the entire registry before enabling clients for already-open buffers.
require('features.language_install').setup()
