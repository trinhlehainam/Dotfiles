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

describe('project root changes during a session', function()
  local base, file

  local function find(path)
    return project_json.find_root_for_path(path)
  end

  ---Another program adds a marker while Neovim gets no event.
  local function add_marker(root, marker)
    vim.fn.mkdir(h.join(root, marker), 'p')
  end

  before_each(function()
    h.reset_to_scratch()
    project_json.invalidate()
    base = vim.fs.normalize(vim.uv.fs_realpath(h.new_base()))
    file = h.join(base, 'src', 'demo.lua')
    h.write_file(file, '')
  end)

  it('keeps a directory separate from its parent and its files', function()
    add_marker(base, '.git')
    local nested = h.join(base, 'nested')
    add_marker(nested, '.vscode')

    for _ = 1, 2 do
      assert.equals(base, find(h.join(base, 'new.lua')))
      assert.equals(nested, find(nested))
      assert.equals(nested, find(h.join(nested, 'new.lua')))
      assert.equals(base, find(base))
    end
  end)

  for _, event in ipairs({
    'FocusGained',
    'VimResume',
    'ShellCmdPost',
    'ShellFilterPost',
    'TermClose',
  }) do
    it('finds added, nested and removed markers after ' .. event, function()
      local function changed()
        vim.api.nvim_exec_autocmds(event, { group = 'project-settings' })
      end
      local src = h.join(base, 'src')
      assert.is_nil(find(file))

      add_marker(base, '.git')
      changed()
      assert.equals(base, find(file))

      add_marker(src, '.jj')
      changed()
      assert.equals(src, find(file))
      assert.equals(src, find(src))

      vim.fn.delete(h.join(src, '.jj'), 'd')
      changed()
      assert.equals(base, find(file))

      vim.fn.delete(h.join(base, '.git'), 'd')
      changed()
      assert.is_nil(find(file))
    end)
  end

  it('finds a marker created by a shell command', function()
    assert.is_nil(find(file))
    vim.cmd('silent !mkdir ' .. vim.fn.shellescape(h.join(base, '.git'), true))
    assert.equals(base, find(file))
  end)

  it('finds a marker after leaving a special buffer', function()
    h.edit(file)
    assert.is_nil(find(file))
    vim.cmd.new()
    vim.bo.buftype = 'nofile'
    add_marker(base, '.git')
    vim.cmd.wincmd('p')
    assert.equals(base, find(file))
  end)

  it('finds a marker directory created by writing a settings file', function()
    local buf = h.edit(file)
    assert.is_nil(project_json.find_root(buf))
    h.edit(h.join(base, '.nvim', 'tooling.json'))
    vim.cmd('silent write ++p')
    assert.equals(base, project_json.find_root(buf))
  end)

  it('finds a marker after project settings are reloaded', function()
    assert.is_nil(find(file))
    add_marker(base, '.git')
    h.reload()
    assert.equals(base, find(file))
  end)

  it('follows a buffer renamed into another project', function()
    local from, to = h.join(base, 'from'), h.join(base, 'to')
    add_marker(from, '.git')
    add_marker(to, '.git')
    local buf = h.edit(h.join(from, 'demo.lua'))
    assert.equals(from, project_json.find_root(buf))
    vim.cmd.file(vim.fn.fnameescape(h.join(to, 'demo.lua')))
    assert.equals(to, project_json.find_root(buf))
  end)

  it('resolves relative paths and URL names from the current directory', function()
    local previous = vim.fn.getcwd()
    local results = {}
    for _, name in ipairs({ 'one', 'two' }) do
      local root = h.join(base, name)
      add_marker(root, '.git')
      vim.fn.chdir(root)
      results[name] = { find('new.lua'), find('demo://host/new.lua') }
    end
    vim.fn.chdir(previous)
    for name, roots in pairs(results) do
      assert.same({ h.join(base, name), h.join(base, name) }, roots)
    end
  end)

  it('keeps finding roots after many directories', function()
    add_marker(base, '.git')
    for index = 1, 1500 do
      assert.equals(base, find(h.join(base, 'missing' .. index, 'new.lua')))
    end
  end)
end)
