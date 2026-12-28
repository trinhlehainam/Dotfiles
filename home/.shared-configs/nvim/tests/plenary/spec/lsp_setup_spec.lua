local h = require('project_settings_harness')

describe('LSP server setup', function()
  local original
  local original_modules
  local base
  local clients
  local scratch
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
      'codesettings_lua_ls',
      'codesettings_emmylua_ls',
    }) do
      pcall(vim.api.nvim_del_augroup_by_name, name)
    end
    for _, client in ipairs(clients) do
      client:stop(true)
    end
    if scratch then
      pcall(vim.api.nvim_buf_delete, scratch, { force = true })
      scratch = nil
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
            received.first_settings = received.first_settings or received.settings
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

  -- Neovim lists a client once its on_init hooks have run, so the restarted
  -- client has already received its settings when this returns.
  local function restart_client(client)
    vim.cmd('lsp restart ' .. client.name)
    local restarted
    assert.is_true(vim.wait(1000, function()
      for _, candidate in ipairs(vim.lsp.get_clients({ name = client.name })) do
        if candidate.id > client.id then
          restarted = candidate
          return true
        end
      end
    end))
    table.insert(clients, restarted)
    return restarted
  end

  it('preserves server initialization and applies project settings from the client root', function()
    local root = h.mktemp_root(base, 'client-root')
    local other_root = h.mktemp_root(base, 'current-directory')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['Lua.completion.callSnippet'] = 'Replace',
      ['Lua.workspace.checkThirdParty'] = false,
      ['Lua.workspace.library'] = { 'project' },
    })
    h.write_json(h.join(other_root, '.vscode', 'settings.json'), {
      ['Lua.completion.callSnippet'] = 'Both',
    })
    vim.cmd.cd(vim.fn.fnameescape(other_root))

    local native_snippet
    vim.lsp.config('lua_ls', {
      settings = {
        Lua = { completion = { callSnippet = 'Disable' }, workspace = { library = { 'default' } } },
      },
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
    assert.same({ 'default', 'project' }, received.settings.Lua.workspace.library)
    assert.equals('Disable', vim.lsp.config.lua_ls.settings.Lua.completion.callSnippet)
  end)

  it('applies the PHP worktree exclusion only in the workspace that opts in', function()
    local root = h.mktemp_root(base, 'parent')
    local other = h.mktemp_root(base, 'other')
    local example = vim.g.project_settings_test_repo_root .. '/doc/examples/php-worktrees.json'
    assert.equals(1, vim.fn.filereadable(example), example)
    h.write_file(
      h.join(root, '.vscode', 'settings.json'),
      table.concat(vim.fn.readfile(example), '\n')
    )
    use_servers({ intelephense = require('configs.lsp.php').servers.intelephense })
    require('configs.plugins.nvim-lspconfig')

    local _, received = start_client('intelephense', { root_dir = root })
    local settings = received.settings.intelephense
    assert.is_true(vim.tbl_contains(settings.files.exclude, 'worktrees/**'))
    assert.is_true(settings.codeLens.references.enable)
    local _, sibling = start_client('intelephense', { root_dir = other })
    assert.is_nil((sibling.settings.intelephense.files or {}).exclude)
  end)

  it('skips the slow Tailwind class check unless the project turns it on', function()
    local root = h.mktemp_root(base, 'opted-in')
    local other = h.mktemp_root(base, 'default')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['tailwindCSS.lint.suggestCanonicalClasses'] = 'warning',
      ['tailwindCSS.lint.cssConflict'] = 'error',
    })
    -- nvim-lspconfig sets other lint rules; they must survive the merge.
    vim.lsp.config('tailwindcss', {
      settings = { tailwindCSS = { validate = true, lint = { invalidApply = 'error' } } },
    })
    use_servers({ tailwindcss = require('configs.lsp.tailwindcss').servers.tailwindcss })
    require('configs.plugins.nvim-lspconfig')

    local _, default = start_client('tailwindcss', { root_dir = other })
    assert.same({
      tailwindCSS = {
        validate = true,
        lint = { invalidApply = 'error', suggestCanonicalClasses = 'ignore' },
      },
    }, default.settings)

    local _, opted_in = start_client('tailwindcss', { root_dir = root })
    assert.same({
      tailwindCSS = {
        validate = true,
        lint = {
          invalidApply = 'error',
          suggestCanonicalClasses = 'warning',
          cssConflict = 'error',
        },
      },
    }, opted_in.settings)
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
    local uri_b = vim.uri_from_fname(b)
    local _, sent_b = start_client('lua_ls', {
      workspace_folders = { { uri = uri_b, name = 'workspace-b' } },
    })
    local _, sent_go = start_client('gopls', { root_dir = a })
    local single, sent_single = start_client('lua_ls', {})

    local settings_a = { Lua = { workspace = { library = { a .. '/lib' } } } }
    assert.same(settings_a, sent_a.settings)
    assert.same(settings_a, first.settings)
    -- Neovim 0.12 decodes file URIs with backslashes on Windows.
    local library_b = { vim.uri_to_fname(uri_b) .. '/lib' }
    assert.same({ Lua = { workspace = { library = library_b } } }, sent_b.settings)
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
    restart_client(first)
    assert.same({ Lua = { workspace = { library = { 'new' } } } }, received.settings)
  end)

  it('drops removed workspace settings for a server outside the registry', function()
    local root = h.mktemp_root(base, 'unregistered')
    local path = h.join(root, '.vscode', 'settings.json')
    h.write_json(path, { ['gopls.gofumpt'] = true, ['gopls.staticcheck'] = true })
    vim.lsp.config('gopls', { settings = { gopls = { usePlaceholders = true } } })
    use_servers({})
    require('configs.plugins.nvim-lspconfig')

    local first, received = start_client('gopls', { root_dir = root })
    assert.is_true(received.settings.gopls.staticcheck)

    h.write_json(path, { ['gopls.gofumpt'] = true })
    restart_client(first)
    assert.same({ gopls = { gofumpt = true, usePlaceholders = true } }, received.settings)
  end)

  it('keeps project settings when codesettings updates an attached client', function()
    local root = h.mktemp_root(base, 'attached')
    local path = h.join(root, '.vscode', 'settings.json')
    h.write_json(path, { ['Lua.hint.enable'] = true })
    local exits = 0
    use_servers({
      lua_ls = {
        settings = { Lua = { telemetry = { enable = false } } },
        on_exit = function()
          exits = exits + 1
        end,
      },
    })
    require('configs.plugins.nvim-lspconfig')
    -- The deployed config enables this integration. On every LspAttach it merges
    -- its library into client.config.settings and pushes that table to the server.
    require('codesettings.integrations.luals').setup()
    scratch = vim.api.nvim_create_buf(false, true)

    local first, received = start_client('lua_ls', { root_dir = root })
    vim.lsp.buf_attach_client(scratch, first.id)
    assert.is_true(received.settings.Lua.hint.enable)
    assert.equals(1, #received.settings.Lua.workspace.library)
    assert.same(received.settings, first.settings)
    assert.same({ Lua = { telemetry = { enable = false } } }, vim.lsp.config.lua_ls.settings)

    h.write_json(path, { ['Lua.workspace.checkThirdParty'] = false })
    restart_client(first)
    assert.equals(1, exits)
    assert.is_nil(received.settings.Lua.hint)
    assert.is_false(received.settings.Lua.workspace.checkThirdParty)
    assert.equals(1, #received.settings.Lua.workspace.library)
    assert.is_false(received.settings.Lua.telemetry.enable)
  end)

  it('keeps TypeScript executable choices local while applying project editor settings', function()
    local root = h.mktemp_root(base, 'vue')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['vtsls.autoUseWorkspaceTsdk'] = true,
      ['vtsls.typescript.globalTsdk'] = 'custom-sdk',
      ['vtsls.tsserver.globalPlugins'] = { { name = 'project-plugin', location = 'local' } },
      ['typescript.tsdk'] = 'other-sdk',
      ['typescript.tsserver.nodePath'] = 'custom-node',
      ['typescript.tsserver.pluginPaths'] = { 'custom-plugin' },
      ['typescript.inlayHints.parameterNames.enabled'] = 'all',
    })
    use_servers({ vtsls = require('configs.lsp.typescript').servers.vtsls })
    require('configs.plugins.nvim-lspconfig')

    local client, received = start_client('vtsls', { root_dir = root })
    assert.is_false(received.first_settings.vtsls.autoUseWorkspaceTsdk)
    for _, settings in ipairs({ client.settings, received.settings }) do
      assert.is_false(settings.vtsls.autoUseWorkspaceTsdk)
      assert.is_nil(vim.tbl_get(settings, 'vtsls', 'typescript', 'globalTsdk'))
      assert.is_nil(settings.typescript.tsdk)
      assert.is_nil(vim.tbl_get(settings, 'typescript', 'tsserver', 'nodePath'))
      assert.is_nil(vim.tbl_get(settings, 'typescript', 'tsserver', 'pluginPaths'))
      local plugins = settings.vtsls.tsserver.globalPlugins
      assert.equals(1, #plugins)
      assert.equals('@vue/typescript-plugin', plugins[1].name)
      assert.is_true(plugins[1].enableForWorkspaceTypeScriptVersions)
      assert.equals('all', settings.typescript.inlayHints.parameterNames.enabled)
    end
  end)

  it('ignores a parent Rust executable outside a Git worktree or Jujutsu repository', function()
    h.write_json(h.join(base, '.vscode', 'settings.json'), {
      ['rust-analyzer.server.path'] = 'outside',
    })
    h.write_file(h.join(base, 'worktree', '.git'), 'gitdir: ../repo/.git/worktrees/worktree')
    h.mktemp_root(base, 'jj/.jj')
    local settings = require('configs.project.vscode_settings')
    for _, name in ipairs({ 'worktree', 'jj' }) do
      local dir = h.mktemp_root(base, name .. '/src')
      local defaults = { ['rust-analyzer'] = {} }
      local resolved = settings.start_settings(dir, 'rust-analyzer', defaults)
      assert.is_nil(resolved['rust-analyzer'].server)
    end
  end)

  it('gives rust-analyzer current project settings at every start', function()
    local root = h.mktemp_root(base, 'rust')
    local path = h.join(root, '.vscode', 'settings.json')
    h.write_json(path, {
      ['rust-analyzer.check.command'] = 'check',
      ['rust-analyzer.cargo.features'] = { 'one' },
      ['rust-analyzer.cargo.target'] = 'wasm32-unknown-unknown',
    })
    use_servers({})
    require('configs.plugins.nvim-lspconfig')
    vim.lsp.config('rust-analyzer', {})
    package.loaded['rustaceanvim.config.server'] = {
      load_rust_analyzer_settings = function(_, opts)
        return vim.deepcopy(opts.default_settings)
      end,
    }
    dofile(vim.g.project_settings_test_repo_root .. '/lua/plugins/rustaceanvim.lua').init()
    local server = vim.g.rustaceanvim.server

    -- The Cargo workspace can be a folder inside the project.
    local cargo_root = h.join(root, 'backend')
    local defaults = {
      ['rust-analyzer'] = {
        cargo = { features = { 'default' } },
        check = { command = 'clippy', extraArgs = { '--no-deps' } },
      },
    }
    local client, received = start_client('rust-analyzer', {
      root_dir = cargo_root,
      default_settings = defaults,
      settings = server.settings(cargo_root, defaults),
      init_options = { detachedFiles = { 'standalone.rs' } },
      before_init = server.before_init,
    })
    -- cargo check rejects the argument that the plugin adds for clippy.
    local expected = {
      cargo = { features = { 'one' }, target = 'wasm32-unknown-unknown' },
      check = { command = 'check' },
    }
    assert.same(expected, client.settings['rust-analyzer'])
    expected.detachedFiles = { 'standalone.rs' }
    assert.same(expected, received.init_options)

    -- A restart reads the file again and keeps projects that were opened later. Those would not
    -- load next to a detached file.
    local other = { name = 'other', uri = vim.uri_from_fname(h.join(root, 'other')) }
    table.insert(client.workspace_folders, other)
    h.write_json(path, { ['rust-analyzer.cargo.features'] = { 'two' } })
    client = restart_client(client)
    expected = { cargo = { features = { 'two' } }, check = defaults['rust-analyzer'].check }
    assert.same(expected, client.settings['rust-analyzer'])
    assert.same(other, client.workspace_folders[2])

    -- :RustAnalyzer target stores its choice in the config that a restart reuses.
    client.config.settings['rust-analyzer'].cargo.target = 'x86_64-unknown-linux-gnu'
    expected.cargo.target = 'x86_64-unknown-linux-gnu'
    assert.same(expected, restart_client(client).settings['rust-analyzer'])
    assert.same(expected, received.init_options)
    package.loaded['rustaceanvim.config.server'] = nil
  end)

  it('keeps the configured Rust executable when a workspace supplies its own', function()
    local root = h.mktemp_root(base, 'workspace')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['rust-analyzer.server.path'] = 'project-analyzer',
      ['rust-analyzer.cargo.features'] = { 'project' },
    })
    local defaults = { ['rust-analyzer'] = { server = { path = 'user-analyzer' } } }
    local settings = require('configs.project.vscode_settings')
    local resolved = settings.start_settings(root, 'rust-analyzer', defaults)
    assert.equals('user-analyzer', resolved['rust-analyzer'].server.path)
    assert.same({ 'project' }, resolved['rust-analyzer'].cargo.features)
  end)

  it(
    'uses the first Cargo member for shared Rust settings, including reload and restart',
    function()
      local root = h.mktemp_root(base, 'workspace')
      local first = h.join(root, 'one', '.vscode', 'settings.json')
      local function set_features(path, feature)
        h.write_json(path, {
          ['rust-analyzer.cargo.features'] = { feature },
          ['rust-analyzer.server.path'] = 'analyzer-' .. feature,
        })
      end
      set_features(h.join(root, '.vscode', 'settings.json'), 'outer')
      set_features(first, 'inner')
      set_features(h.join(root, 'two', '.vscode', 'settings.json'), 'other')
      use_servers({})
      require('configs.plugins.nvim-lspconfig')
      vim.lsp.config('rust-analyzer', {})
      package.loaded['rustaceanvim.config.server'] = {
        load_rust_analyzer_settings = function(_, opts)
          return vim.deepcopy(opts.default_settings)
        end,
      }
      dofile(vim.g.project_settings_test_repo_root .. '/lua/plugins/rustaceanvim.lua').init()
      local server = vim.g.rustaceanvim.server
      local defaults = { ['rust-analyzer'] = {} }
      local function resolve(member)
        local file = h.join(root, member, 'src', 'main.rs')
        return server.root_dir(file, function(path)
          assert.equals(file, path)
          return root
        end)
      end
      assert.equals(root, resolve('one'))
      local settings = server.settings(root, defaults)
      assert.is_nil(vim.tbl_get(settings, 'rust-analyzer', 'server', 'path'))
      local client = start_client('rust-analyzer', {
        root_dir = root,
        default_settings = defaults,
        settings = settings,
        before_init = server.before_init,
      })
      assert.same({ 'inner' }, client.settings['rust-analyzer'].cargo.features)
      assert.equals(root, resolve('two'))
      set_features(first, 'reloaded')
      local reloaded = server.settings(root, defaults)
      local restarted = restart_client(client).settings
      for _, result in ipairs({ reloaded, restarted }) do
        assert.same({ 'reloaded' }, result['rust-analyzer'].cargo.features)
        assert.is_nil(vim.tbl_get(result, 'rust-analyzer', 'server', 'path'))
      end
      package.loaded['rustaceanvim.config.server'] = nil
    end
  )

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
