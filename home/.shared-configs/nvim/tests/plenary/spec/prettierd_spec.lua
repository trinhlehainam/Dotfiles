local h = require('project_settings_harness')

h.setup()

describe('prettierd warm-up', function()
  local conform = require('conform')
  local system = vim.system
  local has = vim.fn.has
  local exepath = vim.fn.exepath
  local base, runs, original_lsp, start_error

  local function edit(path, lines)
    h.write_file(h.join(base, path), table.concat(lines or { 'const a = 1' }, '\n') .. '\n')
    return h.edit(h.join(base, path))
  end

  local function insert()
    vim.api.nvim_exec_autocmds('InsertEnter', { buffer = 0 })
  end

  before_each(function()
    h.reset_to_scratch()
    base = vim.fs.normalize(h.new_base())
    runs = {}
    original_lsp = package.loaded['configs.lsp']
    package.loaded['configs.lsp'] =
      { formatters = { typescript = { 'prettierd' }, vue = { 'rustywind', 'prettierd' } } }
    package.loaded['features.prettierd'] = nil
    -- Any executable makes the formatter available; nothing is started.
    vim.fn.exepath = function(name)
      return name == 'prettierd' and vim.v.progpath or exepath(name)
    end
    vim.fn.has = function(name)
      return name == 'win32' and 0 or has(name)
    end
    start_error = nil
    vim.system = function(command, options)
      runs[#runs + 1] = { command = command, cwd = options.cwd, stdin = options.stdin }
      if start_error then
        error(start_error)
      end
    end
    require('features.prettierd').setup()
    h.write_json(h.join(base, 'one', 'package.json'), { prettier = vim.empty_dict() })
    h.write_json(h.join(base, 'two', 'package.json'), { prettier = vim.empty_dict() })
  end)

  after_each(function()
    vim.system = system
    vim.fn.has = has
    vim.fn.exepath = exepath
    conform.formatters.prettierd = nil
    package.loaded['configs.lsp'] = original_lsp
    pcall(vim.api.nvim_del_augroup_by_name, 'dotfiles-prettierd')
    require('configs.project.tooling').invalidate()
  end)

  it('formats the buffer once per directory and ignores the result', function()
    local bufnr = edit('one/a.ts', { 'const a = 1', 'const b = 2' })
    insert()
    insert()
    edit('one/src/b.vue')
    insert()
    edit('two/a.ts')
    insert()
    assert.equals(2, #runs)
    assert.same({ 'const a = 1', 'const b = 2' }, runs[1].stdin)
    assert.equals(h.join(base, 'one'), vim.fs.normalize(runs[1].cwd))
    assert.equals(h.join(base, 'two'), vim.fs.normalize(runs[2].cwd))
    assert.is_false(vim.bo[bufnr].modified)
  end)

  it('starts nothing for other files or where formatting on save is off', function()
    edit('one/a.lua')
    insert()
    vim.cmd('enew')
    vim.bo.filetype = 'typescript'
    insert()
    h.write_json(h.join(base, 'off', '.nvim', 'tooling.json'), {
      defaults = { format_on_save = false },
    })
    edit('off/a.ts')
    insert()
    assert.same({}, runs)
  end)

  it('names no file, configuration or Prettier of the project', function()
    edit('one/a.ts')
    insert()
    local command = table.concat(runs[1].command, ' ', 2)
    assert.matches('--no-config', command, 1, true)
    assert.is_nil(command:find(base, 1, true))
    local file = runs[1].command[#runs[1].command]
    assert.equals('ts', vim.fn.fnamemodify(file, ':e'))
    assert.is_truthy(vim.fs.relpath(vim.env.VIMRUNTIME, file))
  end)

  it('starts nothing when the project brings its own prettierd', function()
    local path = h.join(base, 'one', 'node_modules', '.bin', 'prettierd')
    h.write_file(path, '')
    conform.formatters.prettierd = { command = path }
    edit('one/a.ts')
    insert()
    assert.same({}, runs)
  end)

  it('stays quiet when the start fails and tries again in the next buffer', function()
    start_error = 'ENOENT'
    edit('one/a.ts')
    insert()
    start_error = nil
    edit('one/b.ts')
    insert()
    assert.equals(2, #runs)
    edit('one/c.ts')
    insert()
    assert.equals(2, #runs)
  end)

  it('starts nothing on Windows', function()
    vim.fn.has = function(name)
      return name == 'win32' and 1 or has(name)
    end
    vim.api.nvim_del_augroup_by_name('dotfiles-prettierd')
    require('features.prettierd').setup()
    edit('one/a.ts')
    insert()
    assert.same({}, runs)
  end)

  it('waits until prettierd is installed', function()
    vim.fn.exepath = function()
      return ''
    end
    edit('one/a.ts')
    insert()
    assert.same({}, runs)
    vim.fn.exepath = function()
      return vim.v.progpath
    end
    insert()
    assert.equals(1, #runs)
  end)
end)
