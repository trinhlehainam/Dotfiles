local h = require('project_settings_harness')

describe('copyable project configuration', function()
  local root, runtimepath, original_lint

  before_each(function()
    runtimepath = vim.o.runtimepath
    original_lint = package.loaded.lint
    h.setup()
    h.reset_to_scratch()
    root = h.new_base()
    local examples = vim.g.project_settings_test_repo_root .. '/doc/examples/'
    for _, path in ipairs({ '.vscode/settings.json', '.nvim/tooling.json', '.vscode/launch.json' }) do
      local content = vim.fn.readfile(examples .. vim.fs.basename(path))
      h.write_file(h.join(root, path), table.concat(content, '\n'))
    end
  end)

  after_each(function()
    require('configs.project.tooling').invalidate()
    package.loaded.lint = original_lint
    vim.o.runtimepath = runtimepath
    h.reset_to_scratch()
    vim.fn.delete(root, 'rf')
  end)

  it('applies the PHP settings and tool arguments and preserves shell lint policy', function()
    local lint = { linters = { phpstan = { args = { 'analyze' } } } }
    package.loaded.lint = lint
    local buf = h.edit(h.join(root, 'view.inc'))
    h.wait_for_filetype(buf, 'php', 'file association in settings.json')
    h.wait_for_indent(buf, { expandtab = true, tabstop = 4, shiftwidth = 4, softtabstop = 4 })

    local project = require('configs.project')
    assert.is_true(project.get_editor_format_on_save(buf))
    assert.is_false(project.get_tooling_format_on_save(buf))
    assert.is_true(project.get_tooling_lint_on_save(buf))
    assert.same({ 'php_cs_fixer' }, project.get_project_formatters(buf))
    local formatter = require('conform').formatters.php_cs_fixer(buf)
    assert.same({ '--using-cache=no' }, formatter.append_args)
    assert.same({ 'phpstan' }, project.get_project_linters(buf))
    assert.same({ 'analyze', '--memory-limit=1G' }, lint.linters.phpstan().args)

    local template = h.join(root, 'views', 'index.blade.php')
    h.write_file(template, '')
    h.wait_for_filetype(h.edit(template), 'blade', 'Blade file association')
    local shell = h.edit(h.join(root, 'run.sh'))
    h.wait_for_filetype(shell, 'sh', 'shell filetype')
    assert.is_nil(project.get_tooling_lint_on_save(shell))
  end)

  it('loads the Xdebug listener with a valid port and path mapping', function()
    local dap = vim.env.DAP_DIR or (vim.fn.stdpath('data') .. '/lazy/nvim-dap')
    assert.equals(1, vim.fn.isdirectory(dap), 'Missing test plugin: ' .. dap)
    vim.opt.runtimepath:prepend(dap)
    local configs = require('dap.ext.vscode').getconfigs(h.join(root, '.vscode/launch.json'))
    assert.equals(1, #configs)
    assert.equals('php', configs[1].type)
    assert.equals('launch', configs[1].request)
    assert.equals('Listen for Xdebug', configs[1].name)
    local port = configs[1].port
    assert.is_number(port)
    assert.is_true(port % 1 == 0 and port >= 1 and port <= 65535, 'Invalid Xdebug port')
    assert.equals('${workspaceFolder}', configs[1].pathMappings['/var/www/app'])
  end)
end)
