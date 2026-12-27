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

describe('Tailwind file watching', function()
  local has, util = vim.fn.has, package.loaded['lspconfig.util']

  before_each(function()
    -- The upstream file loads this module but calls it only to find a root.
    package.loaded['lspconfig.util'] = {}
  end)

  after_each(function()
    vim.fn.has, package.loaded['lspconfig.util'] = has, util
  end)

  for system, editor_watches in pairs({ linux = false, mac = true, win32 = true }) do
    it(
      (editor_watches and 'stays with' or 'moves out of') .. ' the editor on ' .. system,
      function()
        vim.fn.has = function(feature)
          if feature == 'linux' or feature == 'mac' or feature == 'win32' then
            return feature == system and 1 or 0
          end
          return has(feature)
        end
        local language =
          dofile(vim.g.project_settings_test_repo_root .. '/lua/configs/lsp/tailwindcss.lua')
        local config = vim.tbl_deep_extend(
          'force',
          dofile(lspconfig .. '/lsp/tailwindcss.lua'),
          language.servers.tailwindcss
        )
        assert.equals(
          editor_watches,
          config.capabilities.workspace.didChangeWatchedFiles.dynamicRegistration
        )
      end
    )
  end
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
