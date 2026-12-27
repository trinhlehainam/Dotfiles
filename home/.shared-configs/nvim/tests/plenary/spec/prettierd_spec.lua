local h = require('project_settings_harness')

h.setup()

describe('prettierd warm-up', function()
  local conform = require('conform')
  local system = vim.system
  local base, runs, original_lsp

  local function edit(path, lines)
    h.write_file(h.join(base, path), table.concat(lines or { 'const a = 1' }, '\n') .. '\n')
    return h.edit(h.join(base, path))
  end

  local function insert()
    vim.api.nvim_exec_autocmds('InsertEnter', { group = 'dotfiles-prettierd', buffer = 0 })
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
    conform.formatters.prettierd = { command = vim.v.progpath }
    vim.system = function(command, options)
      runs[#runs + 1] = { file = command[2], cwd = options.cwd, stdin = options.stdin }
    end
    require('features.prettierd').setup()
    h.write_json(h.join(base, 'one', 'package.json'), { prettier = vim.empty_dict() })
    h.write_json(h.join(base, 'two', 'package.json'), { prettier = vim.empty_dict() })
  end)

  after_each(function()
    vim.system = system
    conform.formatters.prettierd = nil
    package.loaded['configs.lsp'] = original_lsp
    vim.api.nvim_del_augroup_by_name('dotfiles-prettierd')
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
    assert.equals(vim.api.nvim_buf_get_name(bufnr), runs[1].file)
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

  it('waits until prettierd is installed', function()
    conform.formatters.prettierd = { command = 'missing-prettierd' }
    edit('one/a.ts')
    insert()
    assert.same({}, runs)
    conform.formatters.prettierd = { command = vim.v.progpath }
    insert()
    assert.equals(1, #runs)
  end)
end)
