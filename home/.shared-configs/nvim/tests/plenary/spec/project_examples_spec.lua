local h = require('project_settings_harness')

describe('copyable project configuration', function()
  it('loads the shipped editor, tooling and Xdebug examples in a project', function()
    h.setup()
    h.reset_to_scratch()
    local root = h.new_base()
    local examples = vim.g.project_settings_test_repo_root .. '/doc/examples/'
    for _, path in ipairs({ '.vscode/settings.json', '.nvim/tooling.json', '.vscode/launch.json' }) do
      local content = vim.fn.readfile(examples .. vim.fs.basename(path))
      h.write_file(h.join(root, path), table.concat(content, '\n'))
    end
    local buf = h.edit(h.join(root, 'view.inc'))
    h.wait_for_filetype(buf, 'php', 'file association in settings.json')
    h.wait_for_indent(buf, { expandtab = true, tabstop = 4, shiftwidth = 4, softtabstop = 4 })

    local project = require('configs.project')
    assert.is_true(project.get_editor_format_on_save(buf))
    assert.is_false(project.get_tooling_format_on_save(buf))
    assert.is_true(project.get_tooling_lint_on_save(buf))
    assert.same({ 'php_cs_fixer' }, project.get_project_formatters(buf))

    local dap = vim.env.DAP_DIR or (vim.fn.stdpath('data') .. '/lazy/nvim-dap')
    vim.opt.runtimepath:prepend(dap)
    vim.cmd.tcd(vim.fn.fnameescape(root))
    local configs = require('dap.ext.vscode').getconfigs()
    assert.equals(1, #configs)
    assert.equals('php', configs[1].type)
    assert.equals('launch', configs[1].request)
    assert.equals('${workspaceFolder}', configs[1].pathMappings['/var/www/app'])
  end)
end)
