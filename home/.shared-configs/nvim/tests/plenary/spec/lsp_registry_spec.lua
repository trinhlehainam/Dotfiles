local modules_dir = vim.g.project_settings_test_repo_root .. '/lua/configs/lsp'
local module_names = {}
for filename in vim.fs.dir(modules_dir) do
  local name = filename:match('^(.*)%.lua$')
  if name and name ~= 'init' and name ~= 'types' then
    table.insert(module_names, name)
  end
end

describe('language tooling registry', function()
  local saved_modules
  local saved_preload

  before_each(function()
    saved_modules = { ['configs.lsp'] = package.loaded['configs.lsp'] }
    saved_preload = package.preload['configs.lsp.lua']
    package.loaded['configs.lsp'] = nil
    for _, name in ipairs(module_names) do
      local module = 'configs.lsp.' .. name
      saved_modules[module] = { value = package.loaded[module] }
      package.loaded[module] = {}
    end
  end)

  after_each(function()
    package.loaded['configs.lsp'] = saved_modules['configs.lsp']
    saved_modules['configs.lsp'] = nil
    for module, saved in pairs(saved_modules) do
      package.loaded[module] = saved.value
    end
    package.preload['configs.lsp.lua'] = saved_preload
  end)

  it(
    'merges tools and linters once in language order with false winning for lint-on-save',
    function()
      package.loaded['configs.lsp.lua'] = {
        filetypes = { 'lua' },
        tools = { 'shared', 'first' },
        parsers = { 'shared' },
        dap = { 'shared' },
        linters = { test = { 'first', 'shared' } },
        lint_on_save = false,
      }
      package.loaded['configs.lsp.python'] = {
        filetypes = { 'python' },
        tools = { 'shared', 'second' },
        parsers = { 'shared', 'second' },
        dap = { 'shared', 'second' },
        linters = { test = { 'shared', 'second' } },
      }

      local registry = require('configs.lsp')

      assert.same({ 'shared', 'first', 'second' }, registry.tools)
      assert.same({ 'shared', 'second' }, registry.parsers)
      assert.same({ 'shared', 'second' }, registry.dap)
      assert.same({ 'first', 'shared', 'second' }, registry.linters.test)
      assert.is_false(registry.lint_on_save.test)
    end
  )

  it('keeps ShellCheck available for manual linting on both shell filetypes', function()
    package.loaded['configs.lsp.bash'] = nil
    local registry = require('configs.lsp')
    for _, filetype in ipairs({ 'sh', 'bash' }) do
      assert.same({ 'shellcheck' }, registry.linters[filetype])
      assert.is_false(registry.lint_on_save[filetype])
    end
  end)

  it('leaves shell scripts alone on save, where a quoting fix can change what they do', function()
    package.loaded['configs.lsp.bash'] = nil
    local conform = package.loaded.conform
    local options
    package.loaded.conform = {
      setup = function(opts)
        options = opts
      end,
    }
    package.loaded['configs.plugins.conform'] = nil
    require('configs.plugins.conform')
    package.loaded.conform = conform

    local buf = vim.api.nvim_create_buf(false, true)
    for _, filetype in ipairs({ 'sh', 'bash' }) do
      vim.bo[buf].filetype = filetype
      assert.is_nil(options.formatters_by_ft[filetype])
      -- bashls would otherwise run shfmt wherever it is installed.
      assert.equals('never', options.format_on_save(buf).lsp_format)
    end
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  local invalid_ownership = {
    {
      name = 'rejects competing server owners',
      modules = {
        lua = { servers = { duplicate = {} } },
        python = { servers = { duplicate = {} } },
      },
      identifier = 'duplicate',
    },
    {
      name = 'rejects an editing tool list with no installation trigger',
      modules = { lua = { tools = { 'lua-language-server' } } },
      identifier = 'lua',
    },
    {
      name = 'rejects a required server package missing from the install list',
      modules = {
        lua = {
          filetypes = { 'lua' },
          tools = {},
          servers = { lua_ls = {} },
          server_tools = { lua_ls = { 'lua-language-server' } },
        },
      },
      identifier = 'lua-language-server',
    },
    {
      name = 'rejects server dependencies declared by the wrong language module',
      modules = { lua = { server_tools = { missing = {} } } },
      identifier = 'missing',
    },
    {
      name = 'rejects competing formatter chains',
      modules = {
        lua = { formatters = { duplicate = { 'one' } } },
        python = { formatters = { duplicate = { 'two' } } },
      },
      identifier = 'duplicate',
    },
  }

  for _, case in ipairs(invalid_ownership) do
    it(case.name, function()
      for language, config in pairs(case.modules) do
        package.loaded['configs.lsp.' .. language] = config
      end
      local ok, err = pcall(require, 'configs.lsp')
      assert.is_false(ok)
      assert.matches(vim.pesc(case.identifier) .. '$', err)
    end)
  end

  it('indexes explicit filetypes, never inferring tool demand from parser companions', function()
    local language = {
      filetypes = { 'cs' },
      parsers = { 'c_sharp', 'json', 'sql' },
      tools = { 'roslyn' },
      debug_tools = { 'netcoredbg' },
      servers = { roslyn = {} },
      server_tools = { roslyn = { 'roslyn' } },
    }
    package.loaded['configs.lsp.csharp'] = language
    local registry = require('configs.lsp')
    assert.same({ language }, registry.by_filetype.cs)
    assert.is_nil(registry.by_filetype.json)
    assert.same({ 'roslyn' }, registry.server_tools.roslyn)
    assert.same({ 'roslyn', 'netcoredbg' }, registry.tools)
    assert.same({ 'roslyn' }, registry.by_filetype.cs[1].tools)
  end)

  it('preserves required module errors instead of silently losing a language', function()
    package.loaded['configs.lsp.lua'] = nil
    package.preload['configs.lsp.lua'] = function()
      error('broken language configuration')
    end

    local ok, err = pcall(require, 'configs.lsp')
    assert.is_false(ok)
    assert.matches('broken language configuration', err, 1, true)
  end)

  it('loads test adapters only when neotest requests them', function()
    local calls = 0
    local fail = false
    local adapter = { name = 'test-adapter' }
    package.loaded['configs.lsp.lua'] = {
      neotest = function()
        calls = calls + 1
        if fail then
          error('broken test adapter')
        end
        return adapter
      end,
    }

    local registry = require('configs.lsp')
    assert.equals(0, calls)
    assert.same({ adapter }, registry.get_neotest_adapters())
    assert.equals(1, calls)

    fail = true
    local ok, err = pcall(registry.get_neotest_adapters)
    assert.is_false(ok)
    assert.matches('broken test adapter', err, 1, true)
  end)
end)

describe('shipped language modules', function()
  local runtimepath = vim.o.runtimepath

  after_each(function()
    vim.o.runtimepath = runtimepath
  end)

  it('registers every module and keeps debug adapters with their package owner', function()
    local registry = require('configs.lsp')
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    for _, dir in ipairs({
      vim.env.MASON_DIR or (plugins .. '/mason.nvim'),
      vim.env.MASON_DAP_DIR or (plugins .. '/mason-nvim-dap.nvim'),
    }) do
      assert.equals(1, vim.fn.isdirectory(dir), 'Missing test plugin: ' .. dir)
      vim.opt.runtimepath:prepend(dir)
    end
    local packages = require('mason-nvim-dap.mappings.source').nvim_dap_to_package
    assert.is_true(vim.tbl_contains(registry.tools, 'lua-language-server'))
    assert.is_true(vim.tbl_contains(registry.dap, 'python'))
    for _, name in ipairs(module_names) do
      assert.is_true(vim.tbl_contains(registry.module_names, name), 'Unregistered: ' .. name)
      local language = require('configs.lsp.' .. name)
      for _, filetype in ipairs(language.filetypes or {}) do
        assert.is_true(vim.tbl_contains(registry.by_filetype[filetype] or {}, language), filetype)
      end
      for _, adapter in ipairs(language.dap or {}) do
        assert.is_string(packages[adapter], 'Unknown Mason DAP adapter: ' .. adapter)
        assert.is_true(vim.tbl_contains(language.debug_tools or {}, packages[adapter]), name)
        assert.is_false(vim.tbl_contains(language.tools or {}, packages[adapter]), name)
      end
    end
  end)
end)
