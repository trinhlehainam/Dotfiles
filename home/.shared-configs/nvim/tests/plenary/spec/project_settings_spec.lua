local h = require('project_settings_harness')
local child = require('child_nvim')
local project = require('configs.project')
local vscode_settings = require('configs.project.vscode_settings')

h.setup()

describe('project settings regression', function()
  local base

  before_each(function()
    h.reset_to_scratch()
    base = h.new_base()
  end)

  it('keeps project indentation authoritative after BufReadPost changes', function()
    local root = h.mktemp_root(base, 'guess-indent-root')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['[php]'] = {
        ['editor.insertSpaces'] = true,
        ['editor.tabSize'] = 4,
        ['editor.detectIndentation'] = false,
      },
    })

    local file = h.join(root, 'sample.php')
    h.write_file(file, "<?php\n\tif (true) {\n\t\techo 'tabs';\n\t}\n")

    local bufnr = h.edit(file)
    local expected = {
      expandtab = true,
      tabstop = 4,
      shiftwidth = 4,
      softtabstop = 4,
    }

    h.wait_for_filetype(bufnr, 'php', 'php filetype should be detected')
    h.wait_for_indent(
      bufnr,
      expected,
      'project settings should win after BufReadPost indentation changes'
    )
  end)

  it('applies filetype settings when a new root is opened after startup', function()
    local root = h.mktemp_root(base, 'later-root')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['[php]'] = {
        ['editor.insertSpaces'] = false,
        ['editor.tabSize'] = 7,
        ['editor.detectIndentation'] = false,
      },
    })

    local file = h.join(root, 'later.php')
    h.write_file(file, "<?php\n  echo 'spaces';\n")

    local bufnr = h.edit(file)
    local expected = {
      expandtab = false,
      tabstop = 7,
      shiftwidth = 7,
      softtabstop = 7,
    }

    h.wait_for_filetype(bufnr, 'php', 'later-opened root should still detect php')
    h.wait_for_indent(
      bufnr,
      expected,
      'later-opened root should apply project indentation on first open'
    )
  end)

  it('clears removed project-managed file associations on reload', function()
    local root = h.mktemp_root(base, 'association-root')
    local settings = h.join(root, '.vscode', 'settings.json')

    h.write_json(settings, {
      ['files.associations'] = {
        ['*.projectunknown'] = 'php',
      },
    })

    local file = h.join(root, 'sample.projectunknown')
    h.write_file(file, '<div>value</div>\n')

    local bufnr = h.edit(file)
    h.wait_for_filetype(bufnr, 'php', 'project file association should set filetype')

    h.write_json(settings, {})
    h.reload()

    h.wait_for_filetype(bufnr, '', 'reload should clear removed project-managed filetype')
  end)

  it('preserves large-file protection when project associations are reapplied', function()
    local root = h.mktemp_root(base, 'bigfile-root')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.custom'] = 'lua' },
    })
    local file = h.join(root, 'large.custom')
    h.write_file(file, 'local value = 1\n')
    local bufnr = h.edit(file)
    vim.bo[bufnr].filetype = 'bigfile'

    require('configs.project.detector').redetect_filetype(bufnr)
    h.reload()

    assert.equals('bigfile', vim.bo[bufnr].filetype)
  end)

  it('restores default indentation when project overrides are removed on reload', function()
    local defaults = h.php_defaults()
    local root = h.mktemp_root(base, 'indent-reset-root')
    local settings = h.join(root, '.vscode', 'settings.json')

    h.write_json(settings, {
      ['[php]'] = {
        ['editor.insertSpaces'] = true,
        ['editor.tabSize'] = 8,
        ['editor.detectIndentation'] = false,
      },
    })

    local file = h.join(root, 'reset.php')
    h.write_file(file, '<?php\n\treturn 1;\n')

    local bufnr = h.edit(file)
    local overridden = {
      expandtab = true,
      tabstop = 8,
      shiftwidth = 8,
      softtabstop = 8,
    }

    h.wait_for_indent(
      bufnr,
      overridden,
      'project-local indent override should apply before reload reset'
    )

    h.write_json(settings, {})
    h.reload()

    h.wait_for_indent(
      bufnr,
      defaults,
      'reload should restore default php indentation after removing project override'
    )
  end)

  it('keeps unmanaged manual filetypes on reload', function()
    local root = h.mktemp_root(base, 'manual-filetype-root')
    local settings = h.join(root, '.vscode', 'settings.json')

    h.write_json(settings, {})

    local file = h.join(root, 'manual.templ')
    h.write_file(file, '<div>manual</div>\n')

    local bufnr = h.edit(file)
    vim.bo[bufnr].filetype = 'html'

    h.write_json(settings, {
      ['[lua]'] = {
        ['editor.tabSize'] = 2,
      },
    })
    h.reload()

    h.wait_for_filetype(bufnr, 'html', 'reload should not clear unmanaged manual filetype')
  end)

  it('keeps unmanaged manual indentation on reload', function()
    local root = h.mktemp_root(base, 'manual-indent-root')
    local settings = h.join(root, '.vscode', 'settings.json')

    h.write_json(settings, {})

    local file = h.join(root, 'manual.php')
    h.write_file(file, "<?php\n  echo 'manual';\n")

    local bufnr = h.edit(file)
    h.wait_for_filetype(
      bufnr,
      'php',
      'php filetype should be detected before manual indent override'
    )

    local manual = {
      expandtab = false,
      tabstop = 3,
      shiftwidth = 3,
      softtabstop = 3,
    }

    vim.bo[bufnr].expandtab = manual.expandtab
    vim.bo[bufnr].tabstop = manual.tabstop
    vim.bo[bufnr].shiftwidth = manual.shiftwidth
    vim.bo[bufnr].softtabstop = manual.softtabstop

    h.write_json(settings, {
      ['[lua]'] = {
        ['editor.insertSpaces'] = false,
      },
    })
    h.reload()

    assert.same(manual, h.read_indent(bufnr))
  end)

  for _, tab_size in ipairs({ 0, -1, 2.5, 10000, 'four' }) do
    it('ignores invalid editor.tabSize ' .. tostring(tab_size), function()
      vim.cmd('messages clear')
      local root = h.mktemp_root(base, 'invalid-tab-size')
      h.write_json(h.join(root, '.vscode', 'settings.json'), {
        ['[php]'] = {
          ['editor.insertSpaces'] = false,
          ['editor.tabSize'] = tab_size,
        },
      })
      local file = h.join(root, 'sample.php')
      h.write_file(file, '<?php\n')

      local bufnr = h.edit(file)
      local expected = h.php_defaults()
      expected.expandtab = false
      h.wait_for_indent(bufnr, expected, 'invalid tab size should not prevent valid settings')
      local warned = vim.wait(1000, function()
        return vim.api.nvim_exec2('messages', { output = true }).output:find('tabSize') ~= nil
      end)
      assert.is_true(warned)
    end)
  end

  it('applies component settings when a buffer changes to a compound filetype', function()
    local root = h.mktemp_root(base, 'compound-filetype')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['[html]'] = { ['editor.tabSize'] = 3 },
    })
    local file = h.join(root, 'sample.txt')
    h.write_file(file, '')
    local bufnr = h.edit(file)

    vim.bo[bufnr].filetype = 'html.php'

    assert.equals(3, vim.bo[bufnr].shiftwidth)
  end)

  it('applies the single-language override on top of shared language settings', function()
    local root = h.mktemp_root(base, 'language-blocks')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['[lua]'] = { ['editor.tabSize'] = 3 },
      ['[lua][php]'] = { ['editor.tabSize'] = 4, ['editor.formatOnSave'] = true },
      ['[php][lua]'] = { ['editor.tabSize'] = 6, ['editor.formatOnSave'] = false },
    })
    for filetype, width in pairs({ lua = 3, php = 6 }) do
      local buf = h.edit(h.join(root, 'example.' .. filetype))
      assert.equals(width, vim.bo[buf].shiftwidth)
      assert.is_false(project.get_editor_format_on_save(buf))
    end
  end)

  it('preserves and restores EditorConfig indentation on new files and reload', function()
    vim.cmd('runtime plugin/editorconfig.lua')
    local root = h.mktemp_root(base, 'editorconfig')
    h.write_file(
      h.join(root, '.editorconfig'),
      'root = true\n[*]\nindent_style = space\nindent_size = 3\n'
    )
    local path = h.join(root, '.vscode', 'settings.json')
    h.write_json(path, { ['[lua]'] = { ['editor.insertSpaces'] = false } })
    local buf = h.edit(h.join(root, 'new.lua'))
    assert.is_true(vim.wait(1000, function()
      return vim.bo[buf].expandtab == false and vim.bo[buf].shiftwidth == 3
    end))
    assert.is_false(vim.bo[buf].expandtab)
    assert.equals(3, vim.bo[buf].shiftwidth)
    h.write_json(path, { ['[lua]'] = { ['editor.tabSize'] = 6 } })
    h.reload()
    assert.is_true(vim.bo[buf].expandtab)
    assert.equals(6, vim.bo[buf].shiftwidth)
    h.write_json(path, vim.empty_dict())
    h.reload()
    assert.equals(3, vim.bo[buf].shiftwidth)
    assert.equals(-1, vim.bo[buf].softtabstop)
  end)

  it('reloads virtual diff buffers using the root supplied by Diffview', function()
    local root = h.mktemp_root(base, 'diff-root')
    local settings = h.join(root, '.vscode', 'settings.json')
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = 'lua'
    h.write_json(settings, { ['[lua]'] = { ['editor.tabSize'] = 3 } })
    require('configs.project.options').apply_filetype_settings_for_root(buf, root)
    assert.equals(3, vim.bo[buf].shiftwidth)
    h.write_json(settings, { ['[lua]'] = { ['editor.tabSize'] = 6 } })
    h.reload()
    assert.equals(6, vim.bo[buf].shiftwidth)
  end)

  local jsonc_cases = {
    {
      name = 'parses JSONC line comments for project file associations',
      file = 'sample.foojsonc',
      settings = [[
{
  // Match a project file.
  "files.associations": { "*.foojsonc": "php" }
}
]],
    },
    {
      name = 'parses JSONC block comments for per-filetype editor settings',
      file = 'sample.php',
      settings = [[
{
  /* Override PHP indentation. */
  "[php]": { "editor.insertSpaces": false, "editor.tabSize": 6, "editor.detectIndentation": false }
}
]],
      expandtab = false,
      tab_size = 6,
    },
    {
      name = 'parses JSONC trailing commas for file associations and editor settings',
      file = 'sample.trailjsonc',
      settings = [[
{
  "files.associations": { "*.trailjsonc": "php", },
  "[php]": { "editor.insertSpaces": true, "editor.tabSize": 5, "editor.detectIndentation": false, },
}
]],
      expandtab = true,
      tab_size = 5,
    },
    {
      name = 'preserves comment-like text inside JSON strings',
      file = 'sample.stringjsonc',
      settings = [[
{
  "projectSettingsUrl": "http://example.com//still-a-string/* also literal */",
  "files.associations": { "*.stringjsonc": "php" },
  "[php]": { "editor.insertSpaces": false, "editor.tabSize": 3, "editor.detectIndentation": false }
}
]],
      expandtab = false,
      tab_size = 3,
      url = 'http://example.com//still-a-string/* also literal */',
    },
  }

  for _, case in ipairs(jsonc_cases) do
    it(case.name, function()
      local root = h.mktemp_root(base, 'jsonc')
      h.write_file(h.join(root, '.vscode', 'settings.json'), case.settings)
      local file = h.join(root, case.file)
      h.write_file(file, "<?php\n  echo 'jsonc';\n")
      local buf = h.edit(file)

      h.wait_for_filetype(buf, 'php', case.name)
      if case.tab_size then
        h.wait_for_indent(buf, {
          expandtab = case.expandtab,
          tabstop = case.tab_size,
          shiftwidth = case.tab_size,
          softtabstop = case.tab_size,
        }, case.name)
      end
      if case.url then
        assert.equals(case.url, vscode_settings.read(root).projectSettingsUrl)
      end
    end)
  end

  it('ignores list-shaped associations and editor settings', function()
    local root = h.mktemp_root(base, 'invalid-settings')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { 'php' },
      ['[lua]'] = { editor = { 'editor.tabSize', 7 } },
    })

    local baseline = h.read_indent(h.edit(h.join(base, 'outside.lua')))
    local buf = h.edit(h.join(root, 'sample.lua'))
    assert.equals('lua', vim.bo[buf].filetype)
    assert.same(baseline, h.read_indent(buf))
    assert.is_nil(project.get_editor_format_on_save(buf))
  end)

  it('expands brace globs in project file associations', function()
    local root = h.mktemp_root(base, 'brace-expansion-root')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.{fooassoc,barassoc}'] = 'php' },
    })

    for _, extension in ipairs({ 'fooassoc', 'barassoc' }) do
      local file = h.join(root, 'sample.' .. extension)
      h.write_file(file, "<?php\n  echo 'brace';\n")
      h.wait_for_filetype(h.edit(file), 'php', 'brace expansion should match ' .. extension)
    end
  end)
end)

describe('project settings bootstrap', function()
  local function boot(vscode, specs, check)
    local root = h.mktemp_root(h.new_base(), 'bootstrap')
    local file = h.join(root, 'sample.projectboot')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.projectboot'] = 'php' },
    })
    h.write_file(file, "<?php\n  echo 'bootstrap';\n")

    child.run({
      cwd = root,
      init = ([[
vim.g.vscode = %s
vim.opt.runtimepath:prepend(%q)
require('configs.bootstrap').setup({
  lazy = {
    config = dofile(vim.env.NVIM_TEST_RUNNER).lazy_options(),
    specs = %s,
  },
})
vim.cmd.edit(%q)

function _G.nvim_test_check()
%s
end

function _G.nvim_test_after_drain()
  local messages = vim.api.nvim_exec2('messages', { output = true }).output
  assert(not messages:find('codesettings.nvim is unavailable', 1, true), messages)
end
]]):format(tostring(vscode), vim.g.project_settings_test_repo_root, specs, file, check),
    })
  end

  it('loads startup-root project settings through init without codesettings warning', function()
    local specs = ([[
{
  {
    dir = %q,
    name = 'codesettings.nvim',
    lazy = false,
    opts = {
      config_file_paths = { '.vscode/settings.json' },
      live_reload = false,
      jsonls_integration = false,
      lua_ls_integration = false,
      root_dir = function()
        return require('configs.project.json').find_root(0)
      end,
    },
    config = function(_, opts)
      require('codesettings').setup(opts)
    end,
  },
}
]]):format(vim.g.project_settings_test_codesettings_dir)
    boot(
      false,
      specs,
      [[
  assert(vim.bo.filetype == 'php', 'startup root did not apply file association: ' .. vim.bo.filetype)
  assert(require('lazy.core.config').plugins['codesettings.nvim']._.loaded)
]]
    )
  end)

  it('uses a new nested project on the first write that loads Conform', function()
    local conform = vim.env.CONFORM_DIR or vim.fn.stdpath('data') .. '/lazy/conform.nvim'
    local specs = ([[
{
  { dir = %q, lazy = false },
  vim.tbl_extend('force', require('plugins.conform'), {
    dir = %q,
    config = function()
      require('plugins.conform').config()
      require('conform').format = function()
        vim.api.nvim_set_current_line('formatted')
      end
    end,
  }),
}
]]):format(vim.g.project_settings_test_codesettings_dir, vim.fs.abspath(conform))
    boot(
      false,
      specs,
      [[
  vim.fn.mkdir('pkg')
  vim.fn.writefile({ 'original' }, 'pkg/demo.lua')
  vim.cmd.edit('pkg/demo.lua')
  -- Keep the root alive through plugin loading, even on a slow CI worker.
  local clock, now = vim.uv.hrtime, vim.uv.hrtime()
  vim.uv.hrtime = function() return now end
  local json = require('configs.project.json')
  json.forget_roots()
  assert(json.find_root(0) == vim.fs.normalize(vim.uv.cwd()), 'expected the outer project')
  assert(not package.loaded.conform, 'Conform should still be lazy')
  vim.fn.mkdir('pkg/.nvim')
  vim.fn.writefile({ '{"defaults":{"format_on_save":false}}' }, 'pkg/.nvim/tooling.json')
  vim.cmd('silent write')
  vim.uv.hrtime = clock
  assert(package.loaded.conform, 'the first write must load Conform')
  assert(vim.fn.readfile('pkg/demo.lua')[1] == 'original', 'outer project formatted the file')
  vim.cmd.edit('other.lua')
  vim.api.nvim_set_current_line('original')
  vim.cmd('silent write')
  assert(vim.fn.readfile('other.lua')[1] == 'formatted', 'outer project should format')
]]
    )
  end)

  it('skips project bootstrap in vscode sessions without codesettings', function()
    boot(
      true,
      '{}',
      [[
  assert(vim.bo.filetype ~= 'php', 'VS Code must skip project file associations')
  assert(vim.fn.exists(':ProjectSettingsReload') == 0, 'VS Code must skip project commands')
  assert(vim.fn.exists('#project-settings') == 0, 'VS Code must skip project autocmds')
  assert(vim.fn.maparg('gcc', 'n') == '<Plug>VSCodeCommentaryLine')
  assert(vim.fn.maparg('gc', 'x') == '<Plug>VSCodeCommentary')
  assert(vim.fn.maparg('<leader>tt', 'n') == "<Cmd>call VSCodeNotify('workbench.view.explorer')<CR>")
  assert(vim.fn.maparg('grn', 'n') == "<Cmd>call VSCodeNotify('editor.action.rename')<CR>")
]]
    )
  end)
end)
