describe('Markuplint on save', function()
  local module_names = {
    'configs.plugins.nvim-lint',
    'configs.lsp',
    'configs.project',
    'lint',
    'lint.linters.markuplint',
    'utils.tool_root',
  }
  local original_modules, base, repo, bufnr, runs, project_linters, linter

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile({ text or '' }, path)
  end

  local function open(path, filetype)
    write(path)
    bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(bufnr, path)
    vim.bo[bufnr].filetype = filetype or 'typescriptreact'
  end

  ---Save, then wait until the lookup has either started Markuplint or cleared its diagnostics.
  ---@return string[] linters that ran
  local function save()
    runs = {}
    local reset, done = vim.diagnostic.reset, false
    vim.diagnostic.reset = function(...)
      done = true
      return reset(...)
    end
    vim.api.nvim_exec_autocmds('BufWritePost', { group = 'nvim-lint', buffer = bufnr })
    local settled = vim.wait(5000, function()
      return done or vim.list_contains(runs, 'markuplint')
    end, 1)
    vim.diagnostic.reset = reset
    assert.is_true(settled, 'Markuplint was neither started nor skipped')
    return runs
  end

  before_each(function()
    original_modules = {}
    for _, name in ipairs(module_names) do
      original_modules[name] = package.loaded[name]
      package.loaded[name] = nil
    end
    base = vim.fn.tempname()
    vim.fn.mkdir(base, 'p')
    base = vim.fs.normalize(assert(vim.uv.fs_realpath(base)))
    repo = base .. '/repo'
    vim.fn.mkdir(repo .. '/.git', 'p')

    project_linters = {}
    linter = { name = 'markuplint', cmd = vim.v.progpath, args = { '--format', 'JSON' } }
    package.loaded['lint.linters.markuplint'] = vim.deepcopy(linter)
    package.loaded['configs.lsp'] = {
      linters = { typescriptreact = { 'markuplint' }, vue = { 'eslint_d', 'markuplint' } },
      lint_on_save = {},
    }
    package.loaded['configs.project'] = {
      get_project_linters = function()
        return project_linters
      end,
      get_tooling_lint_on_save = function() end,
    }
    package.loaded['lint'] = {
      get_namespace = vim.api.nvim_create_namespace,
      try_lint = function(names, options)
        for _, name in ipairs(names) do
          local candidate = name == 'markuplint' and linter or { name = name, cmd = vim.v.progpath }
          if not options or options.filter(candidate) then
            runs[#runs + 1] = name
          end
        end
      end,
    }
    require('configs.plugins.nvim-lint')
  end)

  after_each(function()
    vim.api.nvim_del_augroup_by_name('nvim-lint')
    for _, name in ipairs({ 'Lint', 'LintEnable', 'LintDisable', 'LintToggle' }) do
      vim.api.nvim_del_user_command(name)
    end
    vim.api.nvim_buf_delete(bufnr, { force = true })
    vim.fn.delete(base, 'rf')
    for _, name in ipairs(module_names) do
      package.loaded[name] = original_modules[name]
    end
  end)

  it('is skipped without a config, while other linters still run', function()
    write(repo .. '/package.json', '{"description":"markuplint","scripts":{"lint":"markuplint"}}')
    open(repo .. '/src/a.vue', 'vue')

    assert.same({ 'eslint_d' }, save())
  end)

  it('runs for every documented config file name', function()
    open(repo .. '/a.tsx')
    for _, name in ipairs({
      '.markuplintrc',
      '.markuplintrc.json',
      '.markuplintrc.jsonc',
      '.markuplintrc.yaml',
      '.markuplintrc.yml',
      '.markuplintrc.js',
      '.markuplintrc.cjs',
      '.markuplintrc.mjs',
      '.markuplintrc.ts',
      'markuplint.config.js',
      'markuplint.config.cjs',
      'markuplint.config.mjs',
      'markuplint.config.ts',
      'markuplint.config.jsonc',
    }) do
      write(repo .. '/' .. name, '{}')
      assert.same({ 'markuplint' }, save(), name)
      vim.fn.delete(repo .. '/' .. name)
    end
  end)

  it('runs for a package.json key or dependency, but not for a malformed manifest', function()
    open(repo .. '/a.tsx')
    write(repo .. '/package.json', '{"markuplint":{"extends":["markuplint:recommended"]}}')
    assert.same({ 'markuplint' }, save())
    write(repo .. '/package.json', '{"devDependencies":{"markuplint":"^5"}}')
    assert.same({ 'markuplint' }, save())
    write(repo .. '/package.json', '{"markuplint":')
    assert.same({}, save())
  end)

  it('finds a monorepo config above the nearest package', function()
    write(repo .. '/.markuplintrc', '{}')
    write(repo .. '/packages/app/package.json', '{"name":"app"}')
    open(repo .. '/packages/app/src/a.tsx')

    assert.same({ 'markuplint' }, save())
  end)

  it('lets the linter decide for a manifest too large to decode on save', function()
    open(repo .. '/a.tsx')
    write(repo .. '/package.json', '{"description":"' .. string.rep('x', 1024 * 1024) .. '"}')
    assert.same({ 'markuplint' }, save())
  end)

  it('finds a config above the repository, as Markuplint does', function()
    write(base .. '/.markuplintrc', '{}')
    open(repo .. '/src/a.tsx')

    assert.same({ 'markuplint' }, save())
  end)

  it('notices a config that another program adds or removes', function()
    open(repo .. '/src/a.tsx')
    assert.same({}, save())
    write(repo .. '/.markuplintrc', '{}')
    assert.same({ 'markuplint' }, save())

    local namespace = vim.api.nvim_create_namespace('markuplint')
    vim.diagnostic.set(namespace, bufnr, { { lnum = 0, col = 0, message = 'old' } })
    vim.fn.delete(repo .. '/.markuplintrc')
    assert.same({}, save())
    assert.same({}, vim.diagnostic.get(bufnr, { namespace = namespace }))
  end)

  it('still runs for HTML files, which need no parser', function()
    open(repo .. '/a.html', 'vue')

    assert.same({ 'eslint_d', 'markuplint' }, save())
  end)

  it('still runs when project tooling lists it or changes its arguments', function()
    open(repo .. '/a.tsx')
    project_linters = { 'markuplint' }
    assert.same({ 'markuplint' }, save())

    project_linters = {}
    linter.args = { '--format', 'JSON', '--config', 'lint/markup.json' }
    assert.same({ 'markuplint' }, save())
  end)

  it('still runs from :Lint', function()
    open(repo .. '/a.tsx')
    runs = {}
    vim.api.nvim_buf_call(bufnr, vim.cmd.Lint)

    assert.same({ 'markuplint' }, runs)
  end)

  local function delay_lookups()
    open(repo .. '/a.tsx')
    runs = {}
    local callbacks = {}
    package.loaded['utils.tool_root'] = {
      is_configured = function(_, _, _, on_done)
        table.insert(callbacks, on_done)
      end,
    }
    return callbacks
  end

  local function write_buffer()
    vim.api.nvim_exec_autocmds('BufWritePost', { group = 'nvim-lint', buffer = bufnr })
  end

  it('ignores an old lookup that would clear diagnostics from a newer save', function()
    local finish = delay_lookups()
    write_buffer()
    write_buffer()
    finish[2](true)
    local ns = vim.api.nvim_create_namespace('markuplint')
    vim.diagnostic.set(ns, bufnr, { { lnum = 0, col = 0, message = 'new' } })
    finish[1](false)
    assert.same({ 'markuplint' }, runs)
    assert.equals(1, #vim.diagnostic.get(bufnr, { namespace = ns }))
  end)

  it('drops pending checks when a manual run or a disable supersedes a save', function()
    local finish = delay_lookups()
    write_buffer()
    vim.api.nvim_buf_call(bufnr, vim.cmd.Lint)
    finish[1](true)
    write_buffer()
    vim.cmd('silent LintDisable')
    vim.cmd('silent LintEnable')
    finish[2](true)
    assert.same({ 'markuplint' }, runs)
  end)

  it('avoids looking for config while the linter is missing', function()
    local finish = delay_lookups()
    linter.cmd = repo .. '/not-installed'
    write_buffer()
    assert.equals(0, #finish)
    assert.same({}, runs)
  end)
end)
