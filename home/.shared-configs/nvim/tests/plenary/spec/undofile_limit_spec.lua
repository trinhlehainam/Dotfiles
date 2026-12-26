describe('Undo files for huge files', function()
  local group = 'dotfiles-undofile-limit'
  -- One line over 10 MB and one well under it.
  local huge = string.rep('x', 11 * 1024 * 1024)
  local root
  local original

  local function path(name)
    return vim.fs.joinpath(root, name)
  end

  local function write(name, lines)
    assert.equals(0, vim.fn.writefile(lines, path(name)))
    return path(name)
  end

  local function edit(file)
    vim.cmd('silent edit ' .. vim.fn.fnameescape(file))
    return vim.api.nvim_get_current_buf()
  end

  local function save()
    vim.cmd('silent write')
  end

  local function lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  local function read_bytes(file)
    local handle = assert(io.open(file, 'rb'))
    local bytes = handle:read('*a')
    handle:close()
    return bytes
  end

  -- Leave an undo file holding one change, then forget the buffer.
  local function with_history(name)
    local file = write(name, { 'one' })
    edit(file)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'two' })
    save()
    vim.cmd.bwipeout()
    local undofile = vim.fn.undofile(file)
    assert.equals(1, vim.fn.filereadable(undofile))
    return file, undofile
  end

  before_each(function()
    original = {
      autoread = vim.go.autoread,
      undodir = vim.go.undodir,
      undofile = vim.go.undofile,
    }
    root = vim.uv.fs_realpath(vim.fn.tempname():match('^(.*)[/\\]')) .. '/' .. vim.uv.hrtime()
    vim.fn.mkdir(path('undo'), 'p')
    package.loaded['configs.options'] = nil
    require('configs.options')
    vim.go.undodir = path('undo')
    vim.cmd('silent enew')
  end)

  after_each(function()
    vim.cmd('silent! %bwipeout!')
    vim.api.nvim_create_augroup(group, { clear = true })
    for name, value in pairs(original) do
      vim.go[name] = value
    end
    vim.bo.undofile = original.undofile
    vim.fn.delete(root, 'rf')
  end)

  it('keeps history across sessions for ordinary files', function()
    edit((with_history('small.txt')))
    assert.is_true(vim.bo.undofile)
    vim.cmd('silent undo')
    assert.same({ 'one' }, lines())
  end)

  it('keeps undo within the session but writes no undo file for a huge file', function()
    local file = write('huge.txt', { huge })
    edit(file)
    assert.is_false(vim.bo.undofile)

    vim.api.nvim_buf_set_lines(0, 0, 0, false, { 'added' })
    save()
    assert.equals(0, vim.fn.filereadable(vim.fn.undofile(file)))
    vim.cmd('silent undo')
    assert.equals(1, vim.api.nvim_buf_line_count(0))
    assert.equals(#huge, #lines()[1])
    assert.equals(path('undo'), vim.go.undodir)
  end)

  it('applies to other buffers one at a time', function()
    local small = edit(write('small.txt', { 'one' }))
    local large = edit(write('huge.txt', { huge }))
    assert.is_true(vim.bo[small].undofile)
    assert.is_false(vim.bo[large].undofile)
    assert.is_true(vim.go.undofile)
  end)

  it('excludes a file that grew before :edit!, until it is reopened', function()
    local file = write('log.txt', { 'one' })
    edit(file)
    write('log.txt', { huge })
    vim.cmd('silent edit!')
    assert.is_false(vim.bo.undofile)
    write('log.txt', { 'one' })
    vim.cmd('silent edit!')
    assert.is_false(vim.bo.undofile)
    vim.cmd.bdelete()
    edit(file)
    assert.is_true(vim.bo.undofile)
  end)

  it('leaves the old undo file intact when a small file grows', function()
    local file, undofile = with_history('grows.txt')
    local before = read_bytes(undofile)
    edit(file)
    vim.api.nvim_buf_set_lines(0, 1, 1, false, { huge })
    save()
    assert.is_false(vim.bo.undofile)
    assert.is_true(before == read_bytes(undofile))
  end)

  it('does not load history into a file that grew outside Neovim', function()
    -- A file saved as one blank line has the same text hash as the empty buffer
    -- that exists while BufReadPre runs.
    local file = write('blank.txt', { '', 'old' })
    edit(file)
    vim.api.nvim_buf_set_lines(0, 1, 2, false, {})
    save()
    vim.cmd.bwipeout()
    write('blank.txt', { 'new', huge })

    edit(file)
    assert.is_false(vim.bo.undofile)
    assert.same({}, vim.fn.undotree().entries)
    vim.cmd('silent! undo')
    assert.equals('new', lines()[1])
    assert.equals(2, vim.api.nvim_buf_line_count(0))
  end)

  it('keeps redo history when an unmodified buffer is excluded on write', function()
    local file = with_history('late.txt')
    vim.cmd('noautocmd silent edit ' .. vim.fn.fnameescape(file))
    vim.api.nvim_buf_set_lines(0, 1, 1, false, { huge })
    vim.cmd('noautocmd silent write')
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { 'three' })
    vim.cmd('silent undo')
    assert.is_false(vim.bo.modified)
    save()
    assert.is_false(vim.bo.undofile)
    vim.cmd('silent redo')
    assert.equals('three', lines()[1])
  end)

  it('respects a local noundofile', function()
    local file = write('private.txt', { 'one' })
    edit(file)
    vim.bo.undofile = false
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'two' })
    save()
    vim.cmd('silent edit!')
    assert.is_false(vim.bo.undofile)
  end)

  it('respects noundofile set after a file was excluded', function()
    local commands = {
      'setlocal noundofile',
      'set noundofile',
      -- OptionSet does not fire for these.
      'noautocmd setlocal noundofile',
    }
    for _, command in ipairs(commands) do
      local file = write('excluded.txt', { 'one', huge })
      edit(file)
      vim.cmd(command)
      vim.api.nvim_buf_set_lines(0, 1, 2, false, {})
      save()
      assert.is_false(vim.bo.undofile, command)
      assert.equals(0, vim.fn.filereadable(vim.fn.undofile(file)), command)
      vim.cmd('silent edit!')
      assert.is_false(vim.bo.undofile, command)
      vim.cmd.bwipeout()
      vim.go.undofile = true
    end
  end)

  it('respects undofile turned on for an excluded file', function()
    local file = write('huge.txt', { huge })
    edit(file)
    vim.cmd('setlocal undofile')
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { 'added' })
    save()
    assert.is_true(vim.bo.undofile)
    assert.equals(1, vim.fn.filereadable(vim.fn.undofile(file)))
  end)

  it('restores undodir and reports the error when the option cannot be changed', function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, write('huge.txt', { huge }))
    local autocmd = vim.api.nvim_get_autocmds({ group = group, event = 'BufReadPre' })[1]
    local bo = vim.bo
    vim.bo = setmetatable({}, {
      __index = function()
        return setmetatable({}, {
          __index = { undofile = true },
          __newindex = function()
            error('option failure')
          end,
        })
      end,
    })
    local ok, err = pcall(autocmd.callback, { buf = buf, match = path('huge.txt') })
    vim.bo = bo
    assert.is_false(ok)
    assert.is_truthy(tostring(err):find('option failure', 1, true))
    assert.equals(path('undo'), vim.go.undodir)
  end)

  it('measures the target of a symlink', function()
    local target = write('huge.txt', { huge })
    local link = path('link.txt')
    local linked = vim.uv.fs_symlink(target, link)
    if not linked then
      return pending('Symlinks are not available')
    end
    edit(link)
    assert.is_false(vim.bo.undofile)
  end)

  it('leaves missing files and URL buffers alone', function()
    edit(path('missing.txt'))
    assert.is_true(vim.bo.undofile)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one' })
    save()
    assert.equals(1, vim.fn.filereadable(vim.fn.undofile(path('missing.txt'))))

    local remote = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(remote, 'scp://host/file.txt')
    vim.api.nvim_exec_autocmds('BufReadPre', { buffer = remote })
    assert.is_true(vim.bo[remote].undofile)
  end)

  it('applies to files restored from a session', function()
    local small, large = write('small.txt', { 'one' }), write('huge.txt', { huge })
    local session = path('Session.vim')
    edit(small)
    vim.cmd('silent split ' .. vim.fn.fnameescape(large))
    vim.cmd('silent mksession ' .. vim.fn.fnameescape(session))
    vim.cmd('silent only')
    vim.cmd('silent! %bwipeout!')
    vim.cmd('silent source ' .. vim.fn.fnameescape(session))
    assert.is_true(vim.bo[vim.fn.bufnr(small)].undofile)
    assert.is_false(vim.bo[vim.fn.bufnr(large)].undofile)
  end)
end)
