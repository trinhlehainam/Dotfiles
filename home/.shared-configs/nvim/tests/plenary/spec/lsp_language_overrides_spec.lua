local lspconfig = vim.env.LSPCONFIG_DIR or (vim.fn.stdpath('data') .. '/lazy/nvim-lspconfig')

describe('Markdown Oxide in plain projects and Obsidian vaults', function()
  local root, bufnr

  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    bufnr = vim.api.nvim_create_buf(false, true)
  end)

  after_each(function()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    vim.fn.delete(root, 'rf')
  end)

  for _, vault in ipairs({ false, true }) do
    it('preserves daily-note commands in a ' .. (vault and 'vault' or 'plain project'), function()
      if vault then
        vim.fn.mkdir(root .. '/.obsidian')
      end
      local config = vim.tbl_deep_extend(
        'force',
        dofile(lspconfig .. '/lsp/markdown_oxide.lua'),
        require('configs.lsp.markdown').servers.markdown_oxide
      )
      local provided = {
        codeActionProvider = true,
        completionProvider = {},
        definitionProvider = true,
        documentSymbolProvider = true,
        referencesProvider = true,
        renameProvider = true,
        workspaceSymbolProvider = true,
        hoverProvider = true,
      }
      local client = { root_dir = root, server_capabilities = vim.deepcopy(provided) }
      if config.on_init then
        config.on_init(client, {})
      end
      assert.same(vault and { hoverProvider = true } or provided, client.server_capabilities)
      config.on_attach(client, bufnr)
      local commands = vim.api.nvim_buf_get_commands(bufnr, {})
      for _, name in ipairs({ 'LspToday', 'LspTomorrow', 'LspYesterday' }) do
        assert.is_not_nil(commands[name])
      end
    end)
  end
end)

describe('PowerShell Editor Services', function()
  local common = require('utils.common')
  local windows, executable, list_uis = common.IS_WINDOWS, vim.fn.executable, vim.api.nvim_list_uis
  local language, plugin = package.loaded['configs.lsp.powershell'], package.loaded.powershell
  local rpc_start = vim.lsp.rpc.start

  after_each(function()
    common.IS_WINDOWS, vim.fn.executable, vim.api.nvim_list_uis = windows, executable, list_uis
    package.loaded['configs.lsp.powershell'], package.loaded.powershell = language, plugin
    vim.lsp.rpc.start = rpc_start
  end)

  local function load_language(is_windows, ui, pwsh)
    common.IS_WINDOWS = is_windows
    vim.fn.executable = function(cmd)
      return (cmd == 'powershell' or (cmd == 'pwsh' and pwsh)) and 1 or 0
    end
    vim.api.nvim_list_uis = function()
      return ui and { {} } or {}
    end
    package.loaded['configs.lsp.powershell'] = nil
    return require('configs.lsp.powershell')
  end

  it('isolates headless sessions from the Windows console with either shell', function()
    local command
    vim.lsp.rpc.start = function(cmd)
      command = cmd
    end
    local sessions = {}
    for _, pwsh in ipairs({ true, false }) do
      local ps = load_language(true, false, pwsh)
      assert.is_nil(ps.on_ready)
      assert.same({ 'powershell-editor-services' }, ps.server_tools.powershell_es)
      ps.servers.powershell_es.cmd({})
      assert.equals(pwsh and 'pwsh' or 'powershell', command[1])
      assert.is_true(vim.tbl_contains(command, '-Stdio'))
      local index = vim.fn.index(command, '-SessionDetailsPath')
      assert.is_true(index >= 0)
      local session = command[index + 2] -- index() is zero-based, followed by the path.
      assert.equals(vim.fs.dirname(vim.fn.tempname()), vim.fs.dirname(session))
      assert.is_nil(sessions[session])
      sessions[session] = true
    end
  end)

  it('keeps the interactive console when Windows has a UI', function()
    local shell, attached
    package.loaded.powershell = {
      setup = function(opts)
        shell = opts.shell
      end,
      initialize_or_attach = function(buf)
        attached = buf
      end,
    }
    local ps = load_language(true, true, false)
    assert.is_nil(ps.servers)
    require('plugins.powershell').config()
    ps.on_ready(42)
    assert.equals('powershell', shell)
    assert.equals(42, attached)
  end)

  it('requires pwsh on Unix and keeps its terminal support', function()
    local unavailable = load_language(false, false, false)
    assert.is_nil(unavailable.tools)
    assert.same({ 'powershell' }, unavailable.parsers)
    local ps = load_language(false, false, true)
    assert.is_nil(ps.servers)
    assert.is_function(ps.on_ready)
  end)
end)

describe('Ansible validation with Ansible installed', function()
  local common = require('utils.common')
  local executable, is_windows = vim.fn.executable, common.IS_WINDOWS

  before_each(function()
    vim.fn.executable = function(cmd)
      return cmd == 'ansible' and 1 or executable(cmd)
    end
  end)

  after_each(function()
    vim.fn.executable, common.IS_WINDOWS = executable, is_windows
  end)

  for _, windows in ipairs({ true, false }) do
    it('sets the lint policy on ' .. (windows and 'Windows' or 'Unix'), function()
      common.IS_WINDOWS = windows
      local language =
        dofile(vim.g.project_settings_test_repo_root .. '/lua/configs/lsp/ansible.lua')
      local config = vim.tbl_deep_extend(
        'force',
        dofile(lspconfig .. '/lsp/ansiblels.lua'),
        language.servers.ansiblels
      )
      local validation = config.settings.ansible.validation
      assert.is_nil(config.settings.validation)
      assert.is_true(validation.enabled)
      assert.equals(not windows, validation.lint.enabled)
      assert.equals('ansible-lint', validation.lint.path)
      assert.equals(not windows, vim.tbl_contains(language.tools, 'ansible-lint'))
    end)
  end
end)
