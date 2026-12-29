describe('Undo files for large logs', function()
  local group = 'dotfiles-undofile-limit'
  -- A little over 10 MiB without the cost of rendering a single giant line.
  local line = string.rep('x', 4095)
  local line_count = 10 * 1024 * 1024 / (#line + 1) + 1 -- Include the newline.
  local function large_log(first)
    local lines = first and { first } or {}
    for _ = 1, line_count do
      lines[#lines + 1] = line
    end
    return lines
  end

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

  it('keeps history across sessions for small logs', function()
    edit((with_history('small.log')))
    assert.is_true(vim.bo.undofile)
    vim.cmd('silent undo')
    assert.same({ 'one' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('keeps undo within the session but writes no undo file for a large log', function()
    local file = write('large.log', large_log())
    edit(file)
    assert.is_false(vim.bo.undofile)

    vim.api.nvim_buf_set_lines(0, 0, 0, false, { 'added' })
    save()
    assert.equals(0, vim.fn.filereadable(vim.fn.undofile(file)))
    vim.cmd('silent undo')
    assert.equals(line_count, vim.api.nvim_buf_line_count(0))
    assert.equals(line, vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    assert.equals(path('undo'), vim.go.undodir)
  end)

  it('applies to other buffers one at a time', function()
    local small = edit(write('small.log', { 'one' }))
    local large = edit(write('large.log', large_log()))
    assert.is_true(vim.bo[small].undofile)
    assert.is_false(vim.bo[large].undofile)
    assert.is_true(vim.go.undofile)
  end)

  it('excludes a file that grew before :edit!, until it is reopened', function()
    local file = write('reload.log', { 'one' })
    edit(file)
    write('reload.log', large_log())
    vim.cmd('silent edit!')
    assert.is_false(vim.bo.undofile)
    write('reload.log', { 'one' })
    vim.cmd('silent edit!')
    assert.is_false(vim.bo.undofile)
    vim.cmd.bdelete()
    edit(file)
    assert.is_true(vim.bo.undofile)
  end)

  it('keeps persistent undo for large source files, even when the name contains .log', function()
    local file = write('app.log.ts', large_log('original'))
    edit(file)
    assert.is_true(vim.bo.undofile)
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { 'modified' })
    save()
    vim.cmd.bwipeout()
    edit(file)
    vim.cmd('silent undo')
    assert.equals('original', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
  end)

  it('keeps history when a log grows during an editing session', function()
    local file = write('growing.log', { 'original' })
    edit(file)
    vim.api.nvim_buf_set_lines(0, 1, 1, false, large_log())
    save()
    assert.is_true(vim.bo.undofile)
    assert.equals(1, vim.fn.filereadable(vim.fn.undofile(file)))
  end)

  it('does not load history into a file that grew outside Neovim', function()
    -- A file saved as one blank line has the same text hash as the empty buffer
    -- that exists while BufReadPre runs.
    local file = write('blank.log', { '', 'old' })
    edit(file)
    vim.api.nvim_buf_set_lines(0, 1, 2, false, {})
    save()
    vim.cmd.bwipeout()
    write('blank.log', large_log('new'))

    edit(file)
    assert.is_false(vim.bo.undofile)
    assert.same({}, vim.fn.undotree().entries)
    vim.cmd('silent! undo')
    assert.equals('new', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    assert.equals(1 + line_count, vim.api.nvim_buf_line_count(0))
  end)

  it('respects a local noundofile', function()
    local file = write('private.log', { 'one' })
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
      local file = write('excluded.log', large_log('one'))
      edit(file)
      vim.cmd(command)
      vim.api.nvim_buf_set_lines(0, 1, -1, false, {})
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
    local file = write('large.log', large_log())
    edit(file)
    vim.cmd('setlocal undofile')
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { 'added' })
    save()
    assert.is_true(vim.bo.undofile)
    assert.equals(1, vim.fn.filereadable(vim.fn.undofile(file)))
  end)

  it('restores undodir and reports the error when the option cannot be changed', function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, write('large.log', large_log()))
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
    local ok, err = pcall(autocmd.callback, { buf = buf, match = path('large.log') })
    vim.bo = bo
    assert.is_false(ok)
    assert.is_truthy(tostring(err):find('option failure', 1, true))
    assert.equals(path('undo'), vim.go.undodir)
  end)

  it('measures the target of a symlink', function()
    local target = write('large.log', large_log())
    local link = path('link.log')
    local linked = vim.uv.fs_symlink(target, link)
    if not linked then
      return pending('Symlinks are not available')
    end
    edit(link)
    assert.is_false(vim.bo.undofile)
  end)

  it('leaves missing files and URL buffers alone', function()
    edit(path('missing.log'))
    assert.is_true(vim.bo.undofile)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one' })
    save()
    assert.equals(1, vim.fn.filereadable(vim.fn.undofile(path('missing.log'))))

    local remote = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(remote, 'scp://host/file.log')
    vim.api.nvim_exec_autocmds('BufReadPre', { buffer = remote })
    assert.is_true(vim.bo[remote].undofile)
  end)

  it('applies to files restored from a session', function()
    local small, large = write('small.log', { 'one' }), write('large.log', large_log())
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
