describe('LSP buffer features', function()
  local module_names =
    { 'configs.plugins.nvim-lspconfig', 'configs.lsp', 'codesettings', 'features.language_install' }
  local group_names = { 'kickstart-lsp-attach' }
  local original_modules
  local original
  local buffers
  local clients

  local function make_buf()
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'local value = 1' })
    buffers[#buffers + 1] = bufnr
    return bufnr
  end

  local function add_client(id, method)
    clients[id] = {
      id = id,
      supports_method = function(_, requested)
        return requested == method
      end,
    }
  end

  local function emit(event, bufnr, client_id)
    vim.api.nvim_exec_autocmds(event, {
      group = 'kickstart-lsp-attach',
      buffer = bufnr,
      data = { client_id = client_id },
    })
  end

  before_each(function()
    buffers = {}
    clients = {}
    original_modules = {}
    for _, name in ipairs(module_names) do
      original_modules[name] = package.loaded[name]
      package.loaded[name] = nil
    end

    original = {
      get_client_by_id = vim.lsp.get_client_by_id,
      get_clients = vim.lsp.get_clients,
      buf_request = vim.lsp.buf_request,
      config = vim.lsp.config,
      codelens_enable = vim.lsp.codelens.enable,
      diagnostic_config = vim.diagnostic.config,
      keymap_set = vim.keymap.set,
      current_buf = vim.api.nvim_get_current_buf(),
    }

    vim.lsp.get_client_by_id = function(id)
      return clients[id]
    end
    vim.lsp.get_clients = function()
      return {}
    end
    vim.lsp.config = setmetatable({}, { __call = function() end })
    vim.lsp.codelens.enable = function() end
    vim.diagnostic.config = function() end
    vim.keymap.set = function(mode, lhs, rhs, opts)
      if opts and opts.buffer then
        original.keymap_set(mode, lhs, rhs, opts)
      end
    end

    package.loaded['configs.lsp'] = { servers = {} }
    package.loaded['features.language_install'] = { setup = function() end }
    package.loaded['codesettings'] = {
      loader = function()
        return {
          config_file_paths = function(self)
            return self
          end,
          root_dir = function(self)
            return self
          end,
          with_local_settings = function() end,
        }
      end,
    }
    require('configs.plugins.nvim-lspconfig')
  end)

  after_each(function()
    for _, group in ipairs(group_names) do
      pcall(vim.api.nvim_del_augroup_by_name, group)
    end
    vim.api.nvim_set_current_buf(original.current_buf)
    for _, bufnr in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_delete(bufnr, { force = true })
      end
    end

    vim.lsp.get_client_by_id = original.get_client_by_id
    vim.lsp.get_clients = original.get_clients
    vim.lsp.buf_request = original.buf_request
    vim.lsp.config = original.config
    vim.lsp.codelens.enable = original.codelens_enable
    vim.diagnostic.config = original.diagnostic_config
    vim.keymap.set = original.keymap_set
    for _, name in ipairs(module_names) do
      package.loaded[name] = original_modules[name]
    end
  end)

  it('leaves document highlighting to vim-illuminate', function()
    local bufnr = make_buf()
    local document_highlight = vim.lsp.protocol.Methods.textDocument_documentHighlight
    local requests = 0
    vim.lsp.buf_request = function(buf, method, ...)
      if method == document_highlight then
        requests = requests + 1
        return {}
      end
      return original.buf_request(buf, method, ...)
    end
    add_client(7, document_highlight)
    vim.api.nvim_set_current_buf(bufnr)
    emit('LspAttach', bufnr, 7)
    vim.api.nvim_exec_autocmds(
      { 'CursorHold', 'CursorHoldI', 'CursorMoved', 'CursorMovedI' },
      { buffer = bufnr }
    )
    assert.equals(0, requests)
  end)

  it('toggles inlay hints only in the buffer owning the keymap', function()
    local bufnr = make_buf()
    local other_buf = make_buf()
    add_client(7, vim.lsp.protocol.Methods.textDocument_inlayHint)
    emit('LspAttach', bufnr, 7)
    vim.lsp.inlay_hint.enable(false, { bufnr = bufnr })
    vim.lsp.inlay_hint.enable(false, { bufnr = other_buf })

    local toggle
    for _, keymap in ipairs(vim.api.nvim_buf_get_keymap(bufnr, 'n')) do
      if keymap.desc == 'LSP: [T]oggle Inlay [H]ints' then
        toggle = keymap.callback
      end
    end
    assert.is_function(toggle)
    toggle()

    assert.is_true(vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr }))
    assert.is_false(vim.lsp.inlay_hint.is_enabled({ bufnr = other_buf }))
    toggle()
    assert.is_false(vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr }))
  end)
end)
