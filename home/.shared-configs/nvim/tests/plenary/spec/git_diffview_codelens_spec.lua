local codelens = require('utils.lsp_codelens')
local api = vim.api

describe('plugins.git Diffview hooks', function()
  local modules = { 'neogit', 'diffview', 'diffview.lib', 'plugins.git' }
  local original, buffers, hooks, git_cmd, current_view, repos

  local function make_buf(path)
    local bufnr = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(bufnr, 'diffview://repo/1/' .. path)
    buffers[#buffers + 1] = bufnr
    return bufnr
  end

  local function make_view(bufnr)
    local view = { bufnr = bufnr, listeners = {} }
    view.adapter = {
      get_command = function()
        return { 'git' }
      end,
      stage_index_file = function() end,
    }
    view.cur_layout = {
      get_main_win = function()
        return { file = { bufnr = view.bufnr } }
      end,
    }
    view.emitter = {
      on = function(_, event, callback)
        assert.equals('file_open_post', event)
        view.listeners[#view.listeners + 1] = callback
      end,
    }
    return view
  end

  before_each(function()
    original, buffers, repos = {}, {}, {}
    current_view = nil
    for _, name in ipairs(modules) do
      original[name] = package.loaded[name]
    end
    package.loaded['plugins.git'] = nil
    package.loaded.neogit = { setup = function() end }
    package.loaded.diffview = {
      setup = function(config)
        hooks, git_cmd = config.hooks, config.git_cmd
      end,
    }
    package.loaded['diffview.lib'] = {
      get_current_view = function()
        return current_view
      end,
    }
    require('plugins.git')[1].config()
  end)

  after_each(function()
    for _, bufnr in ipairs(buffers) do
      codelens.detach_all(bufnr)
      vim.lsp.codelens.enable(false, { bufnr = bufnr })
      api.nvim_buf_delete(bufnr, { force = true })
    end
    for _, name in ipairs(modules) do
      package.loaded[name] = original[name]
    end
    for _, repo in ipairs(repos) do
      vim.fn.delete(repo, 'rf')
    end
  end)

  it('transfers EOL ownership across files and tabs, leaving other owners intact', function()
    local first, next_file, other_tab = make_buf('first'), make_buf('next'), make_buf('other')
    vim.lsp.codelens.enable(true, { bufnr = first })
    local view, other = make_view(first), make_view(other_tab)
    current_view = view
    hooks.view_opened(view)
    assert.is_true(codelens.is_active(first))
    assert.is_false(vim.lsp.codelens.is_enabled({ bufnr = first }))

    hooks.view_opened(view)
    assert.equals(1, #view.listeners)
    view.bufnr = next_file
    view.listeners[1]()
    assert.is_false(codelens.is_active(first))
    assert.is_true(vim.lsp.codelens.is_enabled({ bufnr = first }))
    assert.is_true(codelens.is_active(next_file))

    codelens.set_context(next_file, 'gitsigns_blame', 'eol')
    hooks.view_leave()
    assert.is_true(codelens.is_active(next_file))
    codelens.clear_context(next_file, 'gitsigns_blame')
    assert.is_false(codelens.is_active(next_file))

    current_view = other
    hooks.view_opened(other)
    assert.equals(1, #other.listeners)
    assert.is_true(codelens.is_active(other_tab))
    hooks.view_leave()
    assert.is_false(codelens.is_active(other_tab))

    current_view = view
    view.bufnr = first
    hooks.view_enter(view)
    assert.is_true(codelens.is_active(first))
    assert.equals(1, #view.listeners)
    hooks.view_closed(view)
    assert.is_false(codelens.is_active(first))
    assert.is_true(vim.lsp.codelens.is_enabled({ bufnr = first }))
  end)

  -- The index side is a writable buffer, and :w stages whatever it holds.
  local function write(path, bytes)
    local file = assert(io.open(path, 'wb'))
    file:write(bytes)
    file:close()
  end

  local function git(dir, ...)
    local result = vim.system({ 'git', '-c', 'core.autocrlf=false', ... }, { cwd = dir }):wait()
    assert.equals(0, result.code, result.stderr)
    return result.stdout
  end

  local function new_repo()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir)
    local repo = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    repos[#repos + 1] = repo
    git(repo, 'init', '-q', '--template=')
    return repo
  end

  local function open_working_file(repo, path, encoding, lines)
    write(repo .. '/' .. path, '')
    local bufnr = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(bufnr, repo .. '/' .. path)
    buffers[#buffers + 1] = bufnr
    vim.bo[bufnr].buftype = ''
    vim.bo[bufnr].fileencoding = encoding
    api.nvim_buf_set_lines(bufnr, 0, -1, false, lines or {})
    return bufnr
  end

  local function read_index_side(repo, path, text, bytes)
    -- Stage raw fixture bytes independently of working-tree-encoding and the working buffer.
    write(repo .. '/blob', bytes or text .. '\n')
    local hash = vim.trim(git(repo, 'hash-object', '-w', '--no-filters', 'blob'))
    git(repo, 'update-index', '--add', '--cacheinfo', '100644', hash, path)
    local bufnr = make_buf(path)
    vim.bo[bufnr].buftype = 'acwrite'
    current_view = current_view or make_view(bufnr)
    api.nvim_create_autocmd('BufWriteCmd', {
      buffer = bufnr,
      callback = function()
        current_view.adapter:stage_index_file({ bufnr = bufnr })
      end,
    })
    api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(text, '\n', { plain = true }))
    vim.bo[bufnr].modified = false
    hooks.diff_buf_read(bufnr, { path = path, toplevel = repo })
    return bufnr
  end

  local function assert_index_side(bufnr, lines, encoding)
    assert.same(lines, api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.equals(encoding, vim.bo[bufnr].fileencoding)
    assert.is_false(vim.bo[bufnr].modified)
  end

  local sjis = vim.iconv('日本語', 'utf-8', 'cp932')

  it('shows staged Shift-JIS text without changing what :wa stages', function()
    assert_index_side(read_index_side(new_repo(), 'sjis.txt', sjis), { '日本語' }, 'cp932')
  end)

  it('stages Japanese lines added to an ASCII file in the encoding of the working file', function()
    local repo = new_repo()
    local bufnr = read_index_side(repo, 'ascii.txt', 'ascii')
    assert_index_side(bufnr, { 'ascii' }, 'utf-8')

    -- Diffview reuses the buffer when it later shows the same file next to the working one.
    open_working_file(repo, 'ascii.txt', 'cp932')
    hooks.diff_buf_win_enter(bufnr, 0, { path = 'ascii.txt', toplevel = repo })
    assert_index_side(bufnr, { 'ascii' }, 'cp932')
  end)

  it('follows the working file when its encoding changes while the diff is open', function()
    local repo = new_repo()
    local lines = { '日本語', '追加' }
    local working = open_working_file(repo, 'converted.txt', 'cp932', lines)
    local bufnr = read_index_side(repo, 'converted.txt', sjis)
    assert_index_side(bufnr, { '日本語' }, 'cp932')

    -- An empty value also means UTF-8.
    for from, to in pairs({ ['utf-8'] = 'utf-8', cp932 = 'cp932', [''] = 'utf-8' }) do
      vim.bo[working].fileencoding = from
      api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
      api.nvim_buf_call(bufnr, function()
        api.nvim_exec_autocmds('BufWriteCmd', { buffer = bufnr })
      end)
      assert.equals(to, vim.bo[bufnr].fileencoding)
    end
  end)

  it(
    'matches a working file opened through a symlink without scanning unrelated buffers',
    function()
      local repo = new_repo()
      local target = repo .. '/real'
      vim.fn.mkdir(target)
      -- A directory junction lets Windows exercise the alias without Developer Mode.
      local flags = { dir = true, junction = vim.fn.has('win32') == 1 }
      assert(vim.uv.fs_symlink(target, repo .. '/alias', flags))
      open_working_file(repo, 'alias/item.txt', 'cp932')
      local bufnr = read_index_side(repo, 'real/item.txt', 'ascii')
      assert_index_side(bufnr, { 'ascii' }, 'cp932')
    end
  )

  it('ignores the encoding of the previous file while Diffview changes its layout', function()
    local repo = new_repo()
    current_view = make_view(open_working_file(repo, 'conflict.txt', 'cp932'))
    open_working_file(repo, 'next.txt', 'utf-8', { 'ascii', '日本語' })
    assert_index_side(read_index_side(repo, 'next.txt', 'ascii'), { 'ascii' }, 'utf-8')
  end)

  it('keeps UTF-8 in the index when git converts the working file', function()
    local repo = new_repo()
    local rules = { '*.txt working-tree-encoding=CP932', 'raw.txt -working-tree-encoding', '' }
    write(repo .. '/.gitattributes', table.concat(rules, '\n'))
    for path, encoding in pairs({ ['attribute.txt'] = 'utf-8', ['raw.txt'] = 'cp932' }) do
      open_working_file(repo, path, 'cp932')
      assert_index_side(read_index_side(repo, path, 'ascii'), { 'ascii' }, encoding)
    end
  end)

  it('blocks :w when staged Shift-JIS bytes would come back as others', function()
    local repo = new_repo()
    open_working_file(repo, 'broken.txt', 'cp932')
    local bufnr = read_index_side(repo, 'broken.txt', sjis .. '\255')
    assert.is_false(vim.bo[bufnr].modifiable)
    assert.is_true(vim.bo[bufnr].readonly)
  end)

  it('does not let u take back the loading of the staged text', function()
    local bufnr = read_index_side(new_repo(), 'undo.txt', 'one')
    api.nvim_buf_call(bufnr, function()
      vim.cmd('silent! undo')
    end)
    assert_index_side(bufnr, { 'one' }, 'utf-8')
  end)

  it('leaves an unsaved staged edit alone when the buffer is shown again', function()
    local repo = new_repo()
    local bufnr = read_index_side(repo, 'edited.txt', 'ascii')
    api.nvim_buf_set_lines(bufnr, 1, -1, false, { '日本' })
    open_working_file(repo, 'edited.txt', 'cp932')
    hooks.diff_buf_read(bufnr, { path = 'edited.txt', toplevel = repo })

    assert.same({ 'ascii', '日本' }, api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.is_true(vim.bo[bufnr].modified)
  end)

  it('stages a CRLF file with its line ends', function()
    local repo = new_repo()
    local bufnr = read_index_side(repo, 'crlf.txt', 'one\ntwo', 'one\r\ntwo\r\n')
    assert_index_side(bufnr, { 'one', 'two' }, 'utf-8')
    assert.equals('dos', vim.bo[bufnr].fileformat)
  end)

  it('keeps a mixed-EOL index read-only after returning to the pane', function()
    local repo = new_repo()
    local bytes = 'one\r\ntwo\n'
    local buf = read_index_side(repo, 'mixed.txt', 'one\ntwo', bytes)
    hooks.diff_buf_win_enter(buf, 0, { path = 'mixed.txt', toplevel = repo })
    assert.is_false(vim.bo[buf].modifiable)
    assert.is_true(vim.bo[buf].readonly)
    assert.has_error(function()
      current_view.adapter:stage_index_file({ bufnr = buf })
    end)
    assert.equals(bytes, git(repo, 'show', ':mixed.txt'))
  end)

  it('removes the BOM from the text and preserves both file boundaries', function()
    local bom = '\239\187\191'
    for _, eol in ipairs({ '\n', '\r\n' }) do
      local path = eol == '\n' and 'unix.txt' or 'dos.txt'
      local buf = read_index_side(new_repo(), path, bom .. 'one\nend', bom .. 'one' .. eol .. 'end')
      assert.same({ 'one', 'end' }, api.nvim_buf_get_lines(buf, 0, -1, false))
      assert.is_true(vim.bo[buf].bomb)
      assert.is_false(vim.bo[buf].endofline)
      assert.is_false(vim.bo[buf].fixendofline)
      assert.is_false(vim.bo[buf].modified)
    end
  end)

  it('keeps the merge side BOM in the text only when Git put it inside the conflict', function()
    local bom = '\239\187\191'
    local repo = new_repo()
    for _, first_line in ipairs({ true, false }) do
      local path = first_line and 'first.txt' or 'later.txt'
      local working = open_working_file(repo, path, 'utf-8')
      vim.bo[working].bomb = not first_line
      local ours = make_buf(path)
      api.nvim_buf_set_lines(ours, 0, -1, false, { bom .. 'ours' })
      vim.bo[ours].modified = false
      vim.bo[ours].modifiable = false
      local ctx = { path = path, toplevel = repo, rev = { stage = 2 } }
      hooks.diff_buf_read(ours, ctx)
      hooks.diff_buf_win_enter(ours, 0, ctx)
      local text = api.nvim_buf_get_lines(ours, 0, 1, false)[1]
      assert.equals(bom .. 'ours', (vim.bo[working].bomb and bom or '') .. text)
      assert.is_false(vim.bo[ours].modifiable)
    end
  end)

  it('leaves short UTF-8 text alone when its bytes also form valid Shift-JIS', function()
    assert_index_side(read_index_side(new_repo(), 'utf8.txt', '日本'), { '日本' }, 'utf-8')
  end)

  it('counts a Shift-JIS file as text, because Diffview shows binary files as empty', function()
    local repo = new_repo()
    write(repo .. '/kanji.txt', vim.iconv('漢字', 'utf-8', 'cp932') .. '\n')
    -- The kind of locale a terminal sets.
    local locale = vim.fn.has('mac') == 1 and 'en_US.UTF-8' or 'C.UTF-8'
    local function run(...)
      local cmd = vim.list_extend(vim.deepcopy(git_cmd), { ... })
      return vim.system(cmd, { cwd = repo, env = { LC_ALL = locale } }):wait()
    end

    assert.equals(0, run('grep', '--no-index', '-I', '-q', '-e', '.').code)
    -- Diffview-plus passes two configuration values before the binary probe.
    local probe = { '-c', 'submodule.recurse=false', '-c', 'core.quotePath=false' }
    vim.list_extend(probe, { 'grep', '-I', '--untracked', '-q', '-e', '.' })
    assert.equals(0, run(unpack(probe)).code)
    -- Searches in the history need the user's locale.
    local show_locale = 'alias.locale=!echo "$LC_ALL"'
    local config = run('-c', 'log.test=fix grep .$', '-c', show_locale, 'locale')
    assert.equals(locale, vim.trim(config.stdout))
    local search = run('-c', show_locale, 'locale', '--grep=fix grep .$')
    assert.equals(locale .. ' --grep=fix grep .$', vim.trim(search.stdout))
  end)
end)
