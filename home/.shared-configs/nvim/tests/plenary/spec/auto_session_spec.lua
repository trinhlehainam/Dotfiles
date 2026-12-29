describe('session buffer restoration', function()
  local placeholder_uri = 'example://session/preview'
  local auto_session_dir = vim.env.AUTO_SESSION_DIR
    or (vim.fn.stdpath('data') .. '/lazy/auto-session')
  assert(vim.fn.isdirectory(auto_session_dir) == 1, 'auto-session missing; set AUTO_SESSION_DIR')
  local original
  local root
  local source
  local session

  local function restore_session()
    local auto_session = require('auto-session')
    auto_session.setup({
      auto_restore = false,
      root_dir = root .. '/sessions',
      session_lens = {
        load_on_setup = false,
        session_control = { control_dir = root .. '/control' },
      },
    })
    return auto_session.restore_session_file(session, { show_message = false })
  end

  local function save_session(with_placeholder)
    vim.cmd.edit(source)
    local source_buf = vim.api.nvim_get_current_buf()
    local placeholder
    if with_placeholder then
      placeholder = vim.api.nvim_create_buf(false, true)
      vim.bo[placeholder].buftype = 'acwrite'
      vim.bo[placeholder].swapfile = false
      vim.api.nvim_buf_set_name(placeholder, placeholder_uri)
      vim.api.nvim_set_current_buf(placeholder)
    end
    vim.cmd.mksession({ session, bang = true })
    if placeholder then
      vim.api.nvim_buf_delete(placeholder, { force = true })
    end
    vim.api.nvim_buf_delete(source_buf, { force = true })
  end

  local function leave_swap(name)
    local writer = root .. '/write-swap.lua'
    local backup = root .. '/saved-swap'
    local metadata = root .. '/swap-info'
    local script = string.format(
      [[
vim.o.swapfile = true
vim.o.updatecount = 200
vim.o.directory = %q
vim.cmd.file(vim.fn.fnameescape(%q))
vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved text' })
vim.cmd('silent preserve')
local path = vim.fn.swapname(vim.api.nvim_get_current_buf())
assert(path ~= '', 'preserve did not create a swapfile')
assert(vim.uv.fs_copyfile(path, %q))
assert(vim.fn.writefile({ path, tostring(vim.fn.getpid()) }, %q) == 0)
vim.cmd('qa!')
]],
      root .. '/swap//',
      name,
      backup,
      metadata
    )
    assert.equals(0, vim.fn.writefile(vim.split(script, '\n'), writer))
    local env = vim.tbl_extend('force', vim.fn.environ(), {
      XDG_CONFIG_HOME = root .. '/config',
      XDG_DATA_HOME = root .. '/data',
      XDG_STATE_HOME = root .. '/state',
      XDG_CACHE_HOME = root .. '/cache',
      NVIM_LOG_FILE = root .. '/nvim.log',
    })
    env.NVIM_APPNAME = nil
    local process = vim.system({
      vim.v.progpath,
      '--headless',
      '--noplugin',
      '-u',
      'NONE',
      '-i',
      'NONE',
      '-l',
      writer,
    }, { text = true, clear_env = true, env = env })
    local result = process:wait(10000)
    assert.equals(0, result.code, result.stdout .. result.stderr)

    -- Restore the exact filename only after the writer has closed and removed it.
    local path, pid = unpack(vim.fn.readfile(metadata))
    assert.equals(process.pid, tonumber(pid))
    assert.equals(vim.uv.fs_realpath(root .. '/swap'), vim.uv.fs_realpath(vim.fs.dirname(path)))
    assert.is_nil(vim.uv.fs_stat(path), 'swap survived clean shutdown')
    assert(vim.uv.fs_copyfile(backup, path))
    local info = vim.fn.swapinfo(path)
    assert.is_nil(info.error)
    assert.equals(1, info.dirty)
    assert.is_true(
      info.pid == 0 or info.pid == process.pid,
      'swap owner did not match the exited writer'
    )
    return path
  end

  before_each(function()
    original = {
      directory = vim.o.directory,
      swapfile = vim.go.swapfile,
      updatecount = vim.o.updatecount,
      sessionoptions = vim.o.sessionoptions,
      this_session = vim.v.this_session,
      session_load = vim.g.SessionLoad,
      errmsg = vim.v.errmsg,
      runtimepath = vim.o.runtimepath,
      buffers = {},
    }
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      original.buffers[buf] = true
    end
    root = vim.fn.tempname()
    vim.fn.mkdir(root .. '/swap', 'p')
    root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
    source = root .. '/source.md'
    session = root .. '/session.vim'
    vim.fn.writefile({ '# Session test' }, source)
    vim.o.directory = root .. '/swap//'
    vim.o.swapfile = true
    vim.o.updatecount = 200
    vim.opt.sessionoptions = { 'blank', 'buffers', 'curdir', 'tabpages' }
    vim.opt.runtimepath:prepend(auto_session_dir)
    local plugin = require('plugins.auto-session')
    if plugin.init then
      plugin.init()
    end
  end)

  after_each(function()
    if package.loaded['auto-session.config'] then
      require('auto-session.config').auto_save = false
    end
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if not original.buffers[buf] then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end
    pcall(vim.api.nvim_del_augroup_by_name, 'auto-session-placeholders')
    vim.o.directory = original.directory
    vim.o.swapfile = original.swapfile
    vim.o.updatecount = original.updatecount
    vim.o.sessionoptions = original.sessionoptions
    vim.v.this_session = original.this_session
    vim.g.SessionLoad = original.session_load
    vim.v.errmsg = original.errmsg
    vim.o.runtimepath = original.runtimepath
    vim.fn.delete(root, 'rf')
  end)

  it('restores special-buffer placeholders without opening or deleting their stale swap', function()
    save_session(true)
    local stale_swap = leave_swap(placeholder_uri)

    assert.is_true(restore_session())
    assert.is_true(require('auto-session.config').auto_save)
    assert.equals(placeholder_uri, vim.api.nvim_buf_get_name(0))
    assert.is_false(vim.bo.swapfile)
    assert.equals('', vim.fn.swapname(vim.api.nvim_get_current_buf()))
    local swaps = vim.fn.glob(root .. '/swap/*', false, true)
    assert.same({ vim.fs.normalize(stale_swap) }, vim.tbl_map(vim.fs.normalize, swaps))
  end)

  it('keeps swap enabled for real files restored by a session', function()
    save_session(false)

    assert.is_true(restore_session())

    assert.equals(vim.fs.normalize(source), vim.fs.normalize(vim.api.nvim_buf_get_name(0)))
    assert.is_true(vim.bo.swapfile)
  end)

  it('still reports stale swap conflicts for real files restored by a session', function()
    save_session(false)
    local stale_swap = leave_swap(source)

    assert.is_false(restore_session())
    assert.is_false(require('auto-session.config').auto_save)
    assert.equals(1, vim.fn.filereadable(stale_swap))
    vim.cmd('silent recover! ' .. vim.fn.fnameescape(source))
    assert.same({ 'unsaved text' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('keeps swap enabled when naming an ordinary buffer outside session restore', function()
    vim.cmd.enew()
    vim.cmd.file(source)

    assert.is_true(vim.bo.swapfile)
  end)

  it('keeps swap enabled when a named buffer is renamed during restore', function()
    local renamed = root .. '/renamed.md'
    vim.fn.writefile({
      'edit ' .. vim.fn.fnameescape(source),
      'file ' .. vim.fn.fnameescape(renamed),
    }, session)

    assert.is_true(restore_session())
    assert.equals(renamed, vim.fs.normalize(vim.api.nvim_buf_get_name(0)))
    assert.is_true(vim.bo.swapfile)
  end)

  it('keeps recovery enabled after a failed restore leaves SessionLoad set', function()
    vim.fn.writefile({
      'let SessionLoad = 1',
      "throw 'session test failure'",
      'unlet SessionLoad',
    }, session)
    assert.is_false(restore_session())
    assert.equals(1, vim.g.SessionLoad)

    vim.cmd.enew()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved user text' })

    vim.cmd.file(root .. '/manual.md')
    assert.is_true(vim.bo.swapfile)
    vim.cmd('silent preserve')
    local swap = vim.fn.swapname(vim.api.nvim_get_current_buf())
    assert.is_not.equals('', swap)
    assert.equals(1, vim.fn.filereadable(swap))
  end)

  it('restores hidden buffers of other tabs when a folder name contains #', function()
    local scope_dir = vim.env.SCOPE_DIR or (vim.fn.stdpath('data') .. '/lazy/scope.nvim')
    assert(vim.fn.isdirectory(scope_dir) == 1, 'scope.nvim missing; set SCOPE_DIR')
    vim.opt.runtimepath:prepend(scope_dir)
    require('scope').setup({})
    local opts = require('plugins.auto-session').opts
    local dir = root .. '/C#/'
    vim.fn.mkdir(dir)
    local function edit(command, name)
      vim.cmd[command](vim.fn.fnameescape(dir .. name))
    end
    local function listed()
      local names = {}
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].buflisted and vim.startswith(vim.api.nvim_buf_get_name(buf), dir) then
          names[#names + 1] = vim.fs.basename(vim.api.nvim_buf_get_name(buf))
        end
      end
      table.sort(names)
      return names
    end

    edit('edit', 'hidden.cs')
    edit('edit', 'first.cs')
    edit('tabedit', 'second.cs')
    local data = opts.save_extra_data()
    vim.cmd('silent! tabonly | silent! %bwipeout!')

    -- A session file only brings back the buffers that were on screen.
    edit('edit', 'first.cs')
    edit('tabedit', 'second.cs')
    opts.restore_extra_data(nil, data)

    assert.same({ 'second.cs' }, listed())
    vim.cmd.tabfirst()
    assert.same({ 'first.cs', 'hidden.cs' }, listed())
    vim.cmd('silent! tabonly')
  end)
end)
