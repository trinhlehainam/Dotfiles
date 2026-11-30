local h = require('project_settings_harness')

describe('LSP server setup', function()
  local original
  local original_modules
  local base
  local clients
  local enabled_configs
  local module_names = {
    'configs.plugins.nvim-lspconfig',
    'configs.lsp',
    'features.language_install',
    'utils.mason_install',
    'mason-registry',
  }

  local function use_servers(servers)
    package.loaded['configs.lsp'] = { servers = servers, server_tools = {}, by_filetype = {} }
  end

  before_each(function()
    base = h.new_base()
    clients = {}
    require('codesettings').setup(require('plugins.codesettings').opts())
    enabled_configs = {}
    original_modules = {}
    for _, name in ipairs(module_names) do
      original_modules[name] = package.loaded[name]
      package.loaded[name] = nil
    end
    original = {
      configs = vim.lsp.config._configs,
      enabled_configs = vim.lsp._enabled_configs,
      enable = vim.lsp.enable,
      codelens_enable = vim.lsp.codelens.enable,
      diagnostic_config = vim.diagnostic.config,
      keymap_set = vim.keymap.set,
      cwd = vim.fn.getcwd(),
    }
    vim.lsp.config._configs = {}
    vim.lsp._enabled_configs = {}
    vim.lsp.enable = function(names)
      for _, name in ipairs(type(names) == 'table' and names or { names }) do
        enabled_configs[name] = vim.deepcopy(vim.lsp.config[name])
      end
    end
    vim.lsp.codelens.enable = function() end
    vim.diagnostic.config = function() end
    vim.keymap.set = function() end
    package.loaded['mason-registry'] = require('fake_mason').new()
  end)

  after_each(function()
    for _, name in ipairs({
      'kickstart-lsp-attach',
      'kickstart-lsp-detach',
      'dotfiles-language-install',
    }) do
      pcall(vim.api.nvim_del_augroup_by_name, name)
    end
    for _, client in ipairs(clients) do
      client:stop(true)
    end
    vim.lsp.config._configs = original.configs
    vim.lsp._enabled_configs = original.enabled_configs
    vim.lsp.enable = original.enable
    vim.lsp.codelens.enable = original.codelens_enable
    vim.diagnostic.config = original.diagnostic_config
    vim.keymap.set = original.keymap_set
    for _, name in ipairs(module_names) do
      package.loaded[name] = original_modules[name]
    end
    vim.cmd.cd(vim.fn.fnameescape(original.cwd))
    vim.fn.delete(base, 'rf')
  end)

  -- Reproduce direct-start callers that extend a resolved config without copying
  -- its nested settings. Capture the messages seen by the server.
  local function start_client(name, overrides)
    local received = {}
    local function transport(dispatchers)
      local closing = false
      local function terminate()
        closing = true
        dispatchers.on_exit(0, 0)
      end
      return {
        request = function(method, params, callback)
          if method == 'initialize' then
            received.init_options = params.initializationOptions
            vim.schedule(function()
              callback(nil, { capabilities = {} })
            end)
          elseif method == 'shutdown' then
            vim.schedule(function()
              callback(nil)
            end)
          end
          return true, 1
        end,
        notify = function(method, params)
          if method == 'workspace/didChangeConfiguration' then
            received.settings = vim.deepcopy(params.settings)
          elseif method == 'exit' then
            terminate()
          end
          return true
        end,
        is_closing = function()
          return closing
        end,
        terminate = terminate,
      }
    end
    local config =
      vim.tbl_deep_extend('force', vim.lsp.config[name], overrides, { cmd = transport })
    local id = assert(vim.lsp.start(config, { attach = false }))
    local client = assert(vim.lsp.get_client_by_id(id))
    table.insert(clients, client)
    assert.is_true(vim.wait(1000, function()
      return client.initialized
    end))
    return client, received
  end

  it('preserves server initialization and applies project settings from the client root', function()
    local root = h.mktemp_root(base, 'client-root')
    local other_root = h.mktemp_root(base, 'current-directory')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['Lua.completion.callSnippet'] = 'Replace',
      ['Lua.workspace.checkThirdParty'] = false,
    })
    h.write_json(h.join(other_root, '.vscode', 'settings.json'), {
      ['Lua.completion.callSnippet'] = 'Both',
    })
    vim.cmd.cd(vim.fn.fnameescape(other_root))

    local native_snippet
    vim.lsp.config('lua_ls', {
      settings = { Lua = { completion = { callSnippet = 'Disable' } } },
      before_init = function(params, config)
        params.initializationOptions = { from_native_hook = true }
        config.settings.Lua.runtime = { version = 'LuaJIT' }
      end,
      on_init = function(client)
        native_snippet = client.settings.Lua.completion.callSnippet
      end,
    })
    use_servers({ lua_ls = { root_dir = root } })
    require('configs.plugins.nvim-lspconfig')

    local _, received = start_client('lua_ls', {})
    assert.same({ from_native_hook = true }, received.init_options)
    assert.equals('LuaJIT', received.settings.Lua.runtime.version)
    assert.equals('Replace', native_snippet)
    assert.is_false(received.settings.Lua.workspace.checkThirdParty)
    assert.equals('Disable', vim.lsp.config.lua_ls.settings.Lua.completion.callSnippet)
  end)

  it('isolates direct clients across workspaces and server names', function()
    local a = h.mktemp_root(base, 'workspace-a')
    local b = h.mktemp_root(base, 'workspace-b')
    for _, root in ipairs({ a, b }) do
      h.write_json(h.join(root, '.vscode', 'settings.json'), {
        ['Lua.workspace.library'] = { '${workspaceFolder}/lib' },
        ['gopls.gofumpt'] = true,
      })
    end
    vim.cmd.cd(b)
    use_servers({ lua_ls = {}, gopls = {} })
    require('configs.plugins.nvim-lspconfig')

    local first, sent_a = start_client('lua_ls', { root_dir = a })
    local _, sent_b = start_client('lua_ls', {
      workspace_folders = { { uri = vim.uri_from_fname(b), name = 'workspace-b' } },
    })
    local _, sent_go = start_client('gopls', { root_dir = a })
    local single, sent_single = start_client('lua_ls', {})

    local settings_a = { Lua = { workspace = { library = { a .. '/lib' } } } }
    assert.same(settings_a, sent_a.settings)
    assert.same(settings_a, first.settings)
    assert.same({ Lua = { workspace = { library = { b .. '/lib' } } } }, sent_b.settings)
    assert.same({ gopls = { gofumpt = true } }, sent_go.settings)
    assert.same({}, single.settings)
    assert.is_nil(sent_single.settings)
    assert.is_nil(vim.lsp.config['*'].settings)
    assert.is_nil(vim.lsp.config.lua_ls.settings)
  end)

  it('drops removed workspace settings on :lsp restart', function()
    local root = h.mktemp_root(base, 'restart')
    local path = h.join(root, '.vscode', 'settings.json')
    h.write_json(path, {
      ['Lua.workspace.library'] = { 'old' },
      ['Lua.hint.enable'] = true,
    })
    use_servers({ lua_ls = {} })
    require('configs.plugins.nvim-lspconfig')
    local first, received = start_client('lua_ls', { root_dir = root })
    assert.same({ 'old' }, received.settings.Lua.workspace.library)

    h.write_json(path, { ['Lua.workspace.library'] = { 'new' } })
    vim.cmd('lsp restart lua_ls')
    local restarted
    assert.is_true(vim.wait(1000, function()
      for _, client in ipairs(vim.lsp.get_clients({ name = 'lua_ls' })) do
        if client.id ~= first.id then
          restarted = client
          return true
        end
      end
    end))
    table.insert(clients, restarted)
    assert.same({ Lua = { workspace = { library = { 'new' } } } }, received.settings)
  end)

  it('configures every server before enabling it for already open buffers', function()
    vim.lsp.config('lua_ls', {
      settings = { Lua = { completion = { callSnippet = 'Disable' } } },
    })
    vim.lsp.config('gopls', { settings = { gopls = { completeUnimported = false } } })
    use_servers({
      lua_ls = {
        settings = { Lua = { completion = { callSnippet = 'Replace' } } },
      },
      gopls = {
        settings = { gopls = { completeUnimported = true } },
      },
    })

    require('configs.plugins.nvim-lspconfig')

    assert.equals(2, vim.tbl_count(enabled_configs))
    assert.equals('Replace', enabled_configs.lua_ls.settings.Lua.completion.callSnippet)
    assert.is_true(enabled_configs.gopls.settings.gopls.completeUnimported)
  end)
end)
