local h = require('project_settings_harness')
local project_json = require('configs.project.json')

h.setup()

describe('project filetype detection', function()
  local base

  before_each(function()
    h.reset_to_scratch()
    base = h.new_base()
  end)

  it('preserves builtin extension detection outside an associated project', function()
    local root = h.mktemp_root(base, 'lua-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.lua'] = 'php' },
    })
    local associated = h.join(root, 'associated.lua')
    h.write_file(associated, '')
    h.wait_for_filetype(h.edit(associated), 'php', 'project association should override lua')

    local unrelated = h.join(base, 'outside', 'unrelated.lua')
    h.write_file(unrelated, '')
    h.wait_for_filetype(
      h.edit(unrelated),
      'lua',
      'outside project should keep builtin lua detection'
    )
  end)

  it('preserves builtin filename detection outside an associated project', function()
    local root = h.mktemp_root(base, 'cmake-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['CMakeLists.txt'] = 'php' },
    })
    local associated = h.join(root, 'CMakeLists.txt')
    h.write_file(associated, '')
    h.wait_for_filetype(
      h.edit(associated),
      'php',
      'project association should override CMakeLists.txt'
    )

    local unrelated = h.join(base, 'outside', 'CMakeLists.txt')
    h.write_file(unrelated, '')
    h.wait_for_filetype(
      h.edit(unrelated),
      'cmake',
      'outside project should keep builtin CMakeLists.txt detection'
    )
  end)

  it('falls back to native detection for invalid filetype names on open and reload', function()
    local root = h.mktemp_root(base, 'invalid-filetypes')
    local settings = h.join(root, '.vscode', 'settings.json')
    local rules = { ['*.py'] = 'plain text', ['*.lua'] = 'lang_name-2.part' }
    h.write_json(settings, { ['files.associations'] = rules })

    assert.equals('python', vim.bo[h.edit(h.join(root, 'script.py'))].filetype)
    local buf = h.edit(h.join(root, 'script.lua'))
    assert.equals('lang_name-2.part', vim.bo[buf].filetype)

    rules['*.lua'] = 'c++'
    h.write_json(settings, { ['files.associations'] = rules })
    h.reload()
    assert.equals('lua', vim.bo[buf].filetype)
  end)

  it('restores builtin extension detection after removing an association', function()
    local root = h.mktemp_root(base, 'removed-lua-project')
    local settings = h.join(root, '.vscode', 'settings.json')
    h.write_json(settings, { ['files.associations'] = { ['*.lua'] = 'php' } })
    local file = h.join(root, 'associated.lua')
    h.write_file(file, '')
    local bufnr = h.edit(file)
    h.wait_for_filetype(bufnr, 'php', 'project association should override lua')

    h.write_json(settings, {})
    h.reload()

    h.wait_for_filetype(bufnr, 'lua', 'removing association should restore builtin lua detection')
  end)

  it('restores builtin filename detection after removing an association', function()
    local root = h.mktemp_root(base, 'removed-cmake-project')
    local settings = h.join(root, '.vscode', 'settings.json')
    h.write_json(settings, { ['files.associations'] = { ['CMakeLists.txt'] = 'php' } })
    local file = h.join(root, 'CMakeLists.txt')
    h.write_file(file, '')
    local bufnr = h.edit(file)
    h.wait_for_filetype(bufnr, 'php', 'project association should override CMakeLists.txt')

    h.write_json(settings, {})
    h.reload()

    h.wait_for_filetype(
      bufnr,
      'cmake',
      'removing association should restore builtin CMakeLists.txt detection'
    )
  end)

  it('applies associations to the first new file opened in a project', function()
    local root = h.mktemp_root(base, 'new-file-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.newprojectassoc'] = 'php' },
    })

    local bufnr = h.edit(h.join(root, 'never-created.newprojectassoc'))

    h.wait_for_filetype(bufnr, 'php', 'first BufNewFile should use project association')
  end)

  it('matches double-star globs with zero or several directories', function()
    local root = h.mktemp_root(base, 'double-star-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['**/*.doublestarassoc'] = 'php' },
    })

    for _, relative in ipairs({ 'sample.doublestarassoc', 'one/two/sample.doublestarassoc' }) do
      local file = h.join(root, relative)
      h.write_file(file, '')
      h.wait_for_filetype(
        h.edit(file),
        'php',
        '** should match zero or more directories: ' .. relative
      )
    end
  end)

  it('keeps parent path associations out of a nested independent project', function()
    local root = h.mktemp_root(base, 'parent-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['**/*.nestedprojectassoc'] = 'php' },
    })
    local parent_file = h.join(root, 'src', 'sample.nestedprojectassoc')
    h.write_file(parent_file, '')
    h.wait_for_filetype(
      h.edit(parent_file),
      'php',
      'parent association should apply in parent project'
    )

    local nested = h.join(root, 'nested')
    h.write_json(h.join(nested, '.vscode', 'settings.json'), {})
    local nested_file = h.join(nested, 'sample.nestedprojectassoc')
    h.write_file(nested_file, '')

    h.wait_for_filetype(
      h.edit(nested_file),
      '',
      'nested project should not inherit parent association'
    )
  end)

  it('preserves manual filetypes for known extensions on reload', function()
    local root = h.mktemp_root(base, 'manual-python-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {})
    local file = h.join(root, 'manual.py')
    h.write_file(file, '')
    local bufnr = h.edit(file)
    h.wait_for_filetype(bufnr, 'python', 'builtin python detection should run first')
    vim.bo[bufnr].filetype = 'text'

    h.reload()

    h.wait_for_filetype(bufnr, 'text', 'reload should preserve manual filetype for known extension')
  end)

  it('matches character classes in association globs', function()
    local root = h.mktemp_root(base, 'character-class-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['file[12].classprojectassoc'] = 'php' },
    })

    for _, number in ipairs({ 1, 2, 3 }) do
      local file = h.join(root, 'file' .. number .. '.classprojectassoc')
      h.write_file(file, '')
      local expected = number < 3 and 'php' or ''
      h.wait_for_filetype(
        h.edit(file),
        expected,
        'character class should match only listed characters'
      )
    end
  end)

  it('preserves character class globs made entirely of brackets', function()
    local root = h.mktemp_root(base, 'bracket-glob')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['[xy]'] = 'lua' },
    })
    assert.equals('lua', vim.bo[h.edit(h.join(root, 'x'))].filetype)
    assert.equals('', vim.bo[h.edit(h.join(root, 'xy'))].filetype)
  end)

  it('coexists with a later large-file detector throughout filetype detection', function()
    local root = h.mktemp_root(base, 'catchall')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.lua'] = 'text' },
    })
    local large = h.join(root, 'large.lua')
    vim.filetype.add({
      pattern = {
        ['.*'] = function(path)
          if path == large then
            return 'bigfile'
          end
        end,
      },
    })
    assert.equals('bigfile', vim.bo[h.edit(large)].filetype)
    local normal = h.edit(h.join(root, 'normal.lua'))
    assert.equals('text', vim.filetype.match({ buf = normal }))
    assert.equals('text', vim.bo[normal].filetype)
  end)

  it('keeps the filetype of a plugin buffer renamed to a matching path', function()
    local root = h.mktemp_root(base, 'preview')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = { ['*.preview'] = 'php' },
    })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = 'help'
    vim.api.nvim_buf_set_name(buf, h.join(root, 'file.preview'))
    assert.equals('help', vim.bo[buf].filetype)
  end)

  it('updates filetype and indentation when a buffer moves between projects', function()
    local from = h.mktemp_root(base, 'from')
    local to = h.mktemp_root(base, 'to')
    for root, filetype in pairs({ [from] = 'lua', [to] = 'php' }) do
      h.write_json(h.join(root, '.vscode', 'settings.json'), {
        ['files.associations'] = { ['*.sample'] = filetype },
        ['[php]'] = { ['editor.tabSize'] = 3 },
      })
    end
    local buf = h.edit(h.join(from, 'demo.sample'))
    assert.equals('lua', vim.bo[buf].filetype)
    vim.cmd.file(vim.fn.fnameescape(h.join(to, 'demo.sample')))
    assert.equals('php', vim.bo[buf].filetype)
    assert.equals(3, vim.bo[buf].shiftwidth)
  end)

  it('gives exact filenames precedence over extension associations', function()
    local root = h.mktemp_root(base, 'precedence-project')
    h.write_json(h.join(root, '.vscode', 'settings.json'), {
      ['files.associations'] = {
        ['*.precedenceassoc'] = 'php',
        ['special.precedenceassoc'] = 'html',
      },
    })
    local file = h.join(root, 'special.precedenceassoc')
    h.write_file(file, '')

    h.wait_for_filetype(
      h.edit(file),
      'html',
      'exact filename should win over extension association'
    )
  end)
end)

describe('project root discovery', function()
  it('uses the nearest marker regardless of marker order', function()
    local root = h.mktemp_root(h.new_base(), 'parent')
    h.write_file(h.join(root, '.git'), 'gitdir: worktree.git\n')
    local nested = h.join(root, 'nested')
    h.write_json(h.join(nested, '.vscode', 'settings.json'), {})

    assert.equals(nested, project_json.find_root_for_path(nested))
    assert.equals(nested, project_json.find_root_for_path(h.join(nested, 'new.php')))
    assert.equals(root, project_json.find_root_for_path(h.join(root, 'new.php')))
  end)

  it('handles existing files and new files under missing directories', function()
    local root = h.mktemp_root(h.new_base(), 'files')
    h.write_json(h.join(root, '.nvim', 'tooling.json'), {})
    local existing = h.join(root, 'existing.php')
    h.write_file(existing, '')

    assert.equals(root, project_json.find_root_for_path(existing))
    assert.equals(root, project_json.find_root_for_path(h.join(root, 'missing', 'new.php')))

    -- An empty path must not pick up the project in the current directory.
    local previous = vim.fn.chdir(root)
    assert.are_not.equal('', previous)
    local empty_root = project_json.find_root_for_path('')
    vim.fn.chdir(previous)
    assert.is_nil(empty_root)
  end)
end)
