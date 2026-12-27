-- Exercise the plugin's actual range write, hash-object and update-index, including
-- metadata that comparing two arrays of Neovim lines cannot detect.
local api = vim.api

describe('Diffview index writes', function()
  local repo, adapter, index, working, original_rtp
  local path, base

  local function git(...)
    local result = vim.system({ 'git', ... }, { cwd = repo }):wait()
    assert.equals(0, result.code, result.stderr)
    return result.stdout
  end

  before_each(function()
    path = 'case.txt'
    original_rtp = vim.o.runtimepath
    local plugin = vim.env.DIFFVIEW_DIR or (vim.fn.stdpath('data') .. '/lazy/diffview-plus.nvim')
    assert.equals(1, vim.fn.isdirectory(plugin), 'Diffview-plus missing; set DIFFVIEW_DIR')
    vim.opt.runtimepath:append(vim.fs.abspath(plugin))
    require('diffview').setup({})
    repo = vim.fn.tempname()
    vim.fn.mkdir(repo)
    git('init', '-q', '--template=')
    local err
    err, adapter = require('diffview.vcs.adapters.git').GitAdapter.create(repo, {})
    assert.is_nil(err)
    working, index = api.nvim_create_buf(false, false), api.nvim_create_buf(false, true)
    vim.bo[index].buftype = 'acwrite'
    api.nvim_create_autocmd('BufWriteCmd', {
      buffer = index,
      nested = true,
      callback = function()
        adapter:stage_index_file({ bufnr = index, path = path, rev = { stage = 0 } })
      end,
    })
  end)

  after_each(function()
    if base then
      api.nvim_buf_delete(base, { force = true })
      base = nil
    end
    api.nvim_buf_delete(index, { force = true })
    api.nvim_buf_delete(working, { force = true })
    vim.fn.delete(repo, 'rf')
    vim.o.runtimepath = original_rtp
  end)

  local function show_comparison(commit)
    local view = { adapter = adapter }
    if commit then
      view.cur_layout = { a = { file = { bufnr = commit } } }
    end
    local ctx = { path = path, toplevel = repo, symbol = commit and 'b' or 'a' }
    require('features.diffview_files').prepare(index, ctx, view)
  end

  local function prepare_index(commit_lines)
    if commit_lines then
      base = api.nvim_create_buf(false, true)
      api.nvim_buf_set_lines(base, 0, -1, false, commit_lines)
      vim.bo[base].modified = false
      vim.bo[base].modifiable = false
      require('features.diffview_files').prepare(base)
    end
    show_comparison(commit_lines and base)
  end

  local function load_index(bytes, lines, commit_lines)
    api.nvim_buf_set_name(working, repo .. '/' .. path)
    api.nvim_buf_set_name(index, 'diffview://repo/:0:/' .. path)
    local file = assert(io.open(repo .. '/' .. path, 'wb'))
    file:write(bytes)
    file:close()
    -- Preserve the fixture bytes independently of the writer's Git settings.
    git('-c', 'core.autocrlf=false', '--literal-pathspecs', 'add', '--', path)
    api.nvim_buf_set_lines(index, 0, -1, false, lines)
    vim.bo[index].modified = false
    prepare_index(commit_lines)
  end

  local function stage(lines)
    api.nvim_buf_call(index, function()
      if lines then
        api.nvim_buf_set_lines(index, 0, -1, false, lines)
      end
      vim.cmd('silent write')
    end)
    return git('show', ':' .. path)
  end

  it('keeps the UTF-8 BOM on ASCII writes next to a Shift-JIS working file', function()
    local bom = '\239\187\191'
    vim.bo[working].fileencoding = 'sjis'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'edit', '追加' })
    load_index(bom .. 'one\n', { bom .. 'one' })
    assert.equals(bom .. 'one\n', stage())
    assert.equals(bom .. 'edit\n', stage({ 'edit' }))
  end)

  it('opens and stages CP932 text that cannot be probed through UTF-16', function()
    local text = '日本語の説明'
    local bytes = vim.iconv(text, 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'cp932'
    load_index(bytes .. '\nold\n', { bytes, 'old' })
    assert.equals(text, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(bytes .. '\nnew\n', stage({ text, 'new' }))
  end)

  it('refuses to drop an index BOM when a hunk adds CP932 text', function()
    local original = '\239\187\191one\n'
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'later' })
    load_index(original, { original:sub(1, -2) })
    local ok, err = pcall(stage, { '追加' })
    assert.is_false(ok)
    assert.matches('BOM', err)
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('restores the first hunk from the commit pane with exactly one BOM', function()
    local bom = '\239\187\191'
    load_index(
      bom .. 'new\nunchanged\n',
      { bom .. 'new', 'unchanged' },
      { bom .. 'old', 'unchanged' }
    )
    -- :diffget copies text, not the source pane's buffer options.
    local first = api.nvim_buf_get_lines(base, 0, 1, false)[1]
    assert.is_false(vim.bo[base].modifiable)
    assert.equals(bom .. 'old\nunchanged\n', stage({ first, 'unchanged' }))
  end)

  local function select_cp932()
    api.nvim_buf_call(index, function()
      vim.cmd('DiffviewIndexCP932')
    end)
  end

  local function expect_refusal(pattern, action)
    local notify = vim.notify
    local warning
    vim.notify = function(message)
      warning = message
    end
    local ok, err = pcall(action or select_cp932)
    vim.notify = notify
    assert.is_true(ok, err)
    assert.matches(pattern, warning)
  end

  it('does not let matching working text reinterpret a staged UTF-8 line', function()
    local first = 'Currency: ¢'
    local original = first .. '\nold\n'
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'Currency: ﾂ｢', '追加' })
    load_index(original, { first, 'old' })
    -- Transfer only the second line, leaving the displayed currency line alone.
    local shown = api.nvim_buf_get_lines(index, 0, 1, false)[1]
    local ok, err = pcall(stage, { shown, '追加' })
    assert.is_false(ok)
    assert.matches('DiffviewIndexCP932', err)
    assert.equals(first, shown)
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
    expect_refusal('edited')
    assert.same({ first, '追加' }, api.nvim_buf_get_lines(index, 0, -1, false))
  end)

  it('keeps the staged encoding for an ASCII edit beside ambiguous bytes', function()
    local first = 'Currency: ¢'
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'Currency: ﾂ｢', 'edit', '追加' })
    load_index(first .. '\nold\nkeep\n', { first, 'old', 'keep' })
    assert.equals(first .. '\nedit\nkeep\n', stage({ first, 'edit', 'keep' }))
    assert.equals('utf-8', vim.bo[index].fileencoding)
  end)

  it('stages just one hunk after explicitly reading ambiguous bytes as CP932', function()
    -- C2 A2 represents two half-width characters in CP932 and a cent sign in UTF-8.
    local bytes = '\194\162'
    local halfwidth = vim.iconv(bytes, 'cp932', 'utf-8')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { halfwidth, '追加', 'later' })
    load_index(bytes .. '\nold\nkeep\n', { bytes, 'old', 'keep' })
    assert.equals('utf-8', vim.bo[index].fileencoding)
    select_cp932()
    assert.is_false(vim.bo[index].modified)
    assert.equals('cp932', vim.bo[index].fileencoding)
    assert.equals(halfwidth, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(bytes .. '\nold\nkeep\n', stage())
    assert.equals(
      bytes .. '\n' .. vim.iconv('追加', 'utf-8', 'cp932') .. '\nkeep\n',
      stage({ halfwidth, '追加', 'keep' })
    )
  end)

  it('keeps an explicit choice when the working pane opens after the index', function()
    local bytes = '\194\162'
    local halfwidth = vim.iconv(bytes, 'cp932', 'utf-8')
    load_index(bytes .. '\nold\nkeep\n', { bytes, 'old', 'keep' })
    select_cp932()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { halfwidth, 'edit', 'later' })
    local ctx = { path = path, toplevel = repo, symbol = 'a' }
    require('features.diffview_files').prepare(index, ctx, { adapter = adapter })
    assert.equals(halfwidth, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(bytes .. '\nedit\nkeep\n', stage({ halfwidth, 'edit', 'keep' }))
  end)

  it('asks for an explicit working-file reload without touching unsaved text', function()
    load_index('¢\nold\n', { '¢', 'old' })
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'unsaved' })
    expect_refusal('edit %++enc=cp932')
    assert.is_true(vim.bo[working].modified)
    assert.equals('utf-8', vim.bo[working].fileencoding)
    assert.same({ '日本', 'unsaved' }, api.nvim_buf_get_lines(working, 0, -1, false))
    assert.same({ '¢', 'old' }, api.nvim_buf_get_lines(index, 0, -1, false))

    -- The same bytes after the user reloads with ++enc=cp932.
    local decoded = vim.iconv('日本', 'cp932', 'utf-8')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { decoded, 'later' })
    select_cp932()
    assert.equals('日本\nold\n', stage({ decoded, 'old' }))
  end)

  it('checks the working reading again before staging an explicitly selected hunk', function()
    local original = '¢\nold\n'
    load_index(original, { '¢', 'old' })
    select_cp932()
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'later' })
    local ok, err = pcall(stage, { '日本', 'old' })
    assert.is_false(ok)
    assert.matches('working pane', err)
    -- Reloading the source cannot fix the text already copied to the index.
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    assert.is_false(pcall(stage))
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('rejects a working hunk copied before a reload even without a first write', function()
    local original = '¢\nold\n'
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'later' })
    load_index(original, { '¢', 'old' }, { '¢', 'previous' })
    select_cp932()
    prepare_index()
    api.nvim_buf_set_lines(index, 0, 1, false, { '日本' })
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('working pane', err)
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('checks a working reload even when the index reading is automatic', function()
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本' })
    load_index('old\n', { 'old' })
    api.nvim_buf_set_lines(index, 0, 1, false, { '日本' })
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('reading changed', err)
    assert.equals('old\n', git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('allows a valid CP932 restore after just visiting an incompatible working pane', function()
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本' })
    local bytes = vim.iconv('追加', 'utf-8', 'cp932')
    load_index('¢\n', { '¢' }, { bytes })
    select_cp932()
    api.nvim_buf_set_lines(index, 0, 1, false, { '追加' })
    show_comparison()
    show_comparison(base)
    assert.equals(bytes .. '\n', stage())
  end)

  it(
    'can still edit an ASCII line when the working reading changes after CP932 selection',
    function()
      vim.bo[working].fileencoding = 'cp932'
      load_index('¢\nold\n', { '¢', 'old' })
      select_cp932()
      vim.bo[working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'keep' })
      api.nvim_buf_set_lines(index, 1, 2, false, { 'keep' })
      assert.equals('¢\nkeep\n', stage())
    end
  )

  it('does not allow a CP932 override on a UTF-8 BOM', function()
    local first = '\239\187\191¢'
    vim.bo[working].fileencoding = 'cp932'
    load_index(first .. '\n', { first })
    expect_refusal('UTF%-8')
    assert.equals(first .. '\n', stage())
  end)

  it('restores the original bytes from a commit read in the same encoding as the index', function()
    -- The UTF-8 bytes for 日本 also form the CP932 string 譌･譛ｬ.
    local first = '日本'
    -- The working file can be open in another window with the default reading.
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '¢', 'new' })
    load_index('¢\nnew\n', { '¢', 'new' }, { first, 'old' })
    select_cp932()
    local restored = api.nvim_buf_get_lines(base, 0, 1, false)[1]
    assert.equals(vim.iconv(first, 'cp932', 'utf-8'), restored)
    assert.is_false(vim.bo[base].modifiable)
    assert.equals(first .. '\nnew\n', stage({ restored, 'new' }))
  end)

  it('uses the same CP932 reading when a cached comparison reuses the index pane', function()
    local original = '日本\nold\nkept\n'
    load_index(original, { '日本', 'old', 'kept' })
    select_cp932()
    prepare_index({ '日本', 'old', 'keep' })
    local first = api.nvim_buf_get_lines(base, 0, 1, false)[1]
    assert.equals(vim.iconv('日本', 'cp932', 'utf-8'), first)
    assert.equals(first, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(original, stage({ first, 'old', 'kept' }))
  end)

  it('preserves pending edits when the commit pane opens after CP932 selection', function()
    load_index('日本\nold\n', { '日本', 'old' })
    select_cp932()
    api.nvim_buf_set_lines(index, 1, 2, false, { 'edit' })
    prepare_index({ '日本', 'previous' })
    local first = api.nvim_buf_get_lines(base, 0, 1, false)[1]
    assert.equals(vim.iconv('日本', 'cp932', 'utf-8'), first)
    assert.same({ first, 'edit' }, api.nvim_buf_get_lines(index, 0, -1, false))
    assert.is_true(vim.bo[index].modified)
    assert.equals('日本\nedit\n', stage())
  end)

  it('blocks a transfer if the newly attached commit cannot be read as CP932', function()
    local original = '¢\nold\n'
    load_index(original, { '¢', 'old' })
    select_cp932()
    expect_refusal('losslessly', function()
      prepare_index({ 'あ', 'previous' })
    end)
    assert.same({ 'あ', 'previous' }, api.nvim_buf_get_lines(base, 0, -1, false))
    local ok, err = pcall(stage, { 'あ', 'old' })
    assert.is_false(ok)
    assert.matches('commit', err)
    prepare_index()
    assert.is_false(pcall(stage))
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('checks the source of pending edits before switching back to the working diff', function()
    local original = '¢\nold\n'
    load_index(original, { '¢', 'old' })
    vim.bo[working].fileencoding = 'cp932'
    select_cp932()
    expect_refusal('losslessly', function()
      prepare_index({ 'あ', 'previous' })
    end)
    api.nvim_buf_set_lines(index, 0, 1, false, { 'あ' })
    prepare_index()
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('commit', err)
    assert.same({ 'あ', 'old' }, api.nvim_buf_get_lines(index, 0, -1, false))
    assert.equals(original, git('show', ':' .. path))
  end)

  it('refuses a partial change from a differently encoded commit', function()
    local bytes = vim.iconv('日本語', 'utf-8', 'cp932')
    load_index(bytes .. '\nnew\n', { bytes, 'new' }, { '日本', 'old' })
    local ok, err = pcall(stage, { '日本', 'new' })
    assert.is_false(ok)
    assert.matches('DiffviewIndexCP932', err)
    assert.equals(bytes .. '\nnew\n', git('show', ':' .. path))
  end)

  it('can explicitly read an ambiguous commit when the index is already CP932', function()
    local bytes = vim.iconv('日本語', 'utf-8', 'cp932')
    load_index(bytes .. '\nnew\n', { bytes, 'new' }, { '日本', 'old' })
    select_cp932()
    local restored = api.nvim_buf_get_lines(base, 0, 1, false)[1]
    assert.equals('日本\nnew\n', stage({ restored, 'new' }))
  end)

  it('uses the commit reading for a cached restore with a CP932 working file', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'あと' })
    load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    assert.equals('日本\nrest\n', stage({ '日本', 'rest' }))
  end)

  it('keeps a complete UTF-8 transfer when the only Japanese line moved', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new', 'あ' })
    load_index(cp932 .. '\nold\n', { cp932, 'old' })
    api.nvim_buf_set_lines(index, 0, -1, false, api.nvim_buf_get_lines(working, 0, -1, false))
    prepare_index({ cp932, 'base' })
    assert.equals('new\nあ\n', stage())
  end)

  it('keeps the commit encoding after moving duplicate lines and undoing a later edit', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    -- Both comparisons show the same text, but the commit uses CP932.
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new', 'あ', 'あ' })
    load_index('あ\nあ\nold\n', { 'あ', 'あ', 'old' }, { 'new', cp932, cp932 })
    api.nvim_buf_set_lines(index, 0, -1, false, api.nvim_buf_get_lines(base, 0, -1, false))
    show_comparison()
    api.nvim_buf_call(index, function()
      -- End the first undo block, as returning to the editor would.
      vim.bo[index].undolevels = vim.bo[index].undolevels
      vim.cmd([[call append(0, 'extra')]])
    end)
    show_comparison(base)
    show_comparison()
    api.nvim_buf_call(index, function()
      vim.cmd('silent undo')
    end)
    assert.equals('new\n' .. cp932 .. '\n' .. cp932 .. '\n', stage())
  end)

  local function check_fresh_copy(middle)
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local restored = vim.iconv(middle, 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'あ', middle, 'x' })
    load_index(cp932 .. '\nold\nx\n', { cp932, 'old', 'x' }, { cp932, restored, 'y' })
    -- Restore only the middle line from the commit. Undo the restore, then
    -- take the same text from the working file as a new, complete transfer.
    api.nvim_buf_set_lines(index, 1, 2, false, { middle })
    show_comparison()
    api.nvim_buf_call(index, function()
      vim.cmd('silent undo')
    end)
    assert.is_false(vim.bo[index].modified)
    assert.equals('あ\n' .. middle .. '\nx\n', stage({ 'あ', middle, 'x' }))
  end

  it(
    'uses the working encoding for a fresh copy after undoing an identical ASCII restore',
    function()
      check_fresh_copy('base')
    end
  )

  it('forgets the source of an undone Japanese hunk when the same text is copied again', function()
    check_fresh_copy('い')
  end)

  it(
    'recovers the source of an earlier hunk after switching views and undoing its replacement',
    function()
      vim.bo[working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(working, 0, -1, false, { 'あ' })
      load_index('old\n', { 'old' })
      api.nvim_buf_set_lines(index, 0, -1, false, { 'あ' })
      prepare_index({ vim.iconv('い', 'utf-8', 'cp932') })
      vim.bo[index].undolevels = vim.bo[index].undolevels
      api.nvim_buf_set_lines(index, 0, -1, false, { 'い' })
      show_comparison()
      show_comparison(base)
      api.nvim_buf_call(index, function()
        vim.cmd('silent undo')
      end)
      assert.equals('あ\n', stage())
    end
  )

  local function navigate(command)
    api.nvim_buf_call(index, function()
      vim.cmd('silent ' .. command)
    end)
  end

  it('restores the original source on redo after revisiting a clean index', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'rest' })
    load_index('old\nrest\n', { 'old', 'rest' }, { cp932, 'rest' })
    api.nvim_buf_set_lines(index, 0, 1, false, { '日本' })
    show_comparison()
    navigate('undo')
    assert.is_false(vim.bo[index].modified)
    show_comparison(base)
    show_comparison()
    navigate('redo')
    assert.equals(cp932 .. '\nrest\n', stage())
    -- A write can change the index baseline while redo is still possible.
    navigate('undo')
    assert.equals('old\nrest\n', stage())
    navigate('redo')
    assert.equals(cp932 .. '\nrest\n', stage())
  end)

  it('remembers a commit hunk undone before the first comparison switch', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
    load_index('rest\n', { 'rest' }, { cp932, 'rest' })
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    navigate('undo')
    show_comparison()
    navigate('redo')
    assert.equals(cp932 .. '\nrest\n', stage())
  end)

  it('does not trust a redone hunk after the working file was read again as CP932', function()
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'rest' })
    load_index('rest\n', { 'rest' })
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    navigate('undo')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    show_comparison()
    navigate('redo')
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('reading changed', err)
    assert.equals('rest\n', git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('keeps the commit reading when only an ASCII hunk completes a working match', function()
    local function cp932(text)
      return vim.iconv(text, 'utf-8', 'cp932')
    end
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'い', 'gap', 'new', 'う' })
    load_index(
      cp932('あ\ngap\nold\nう\n'),
      { cp932('あ'), 'gap', 'old', cp932('う') },
      { cp932('い'), 'gap', 'old', cp932('う') }
    )
    api.nvim_buf_set_lines(index, 0, 1, false, { 'い' })
    show_comparison()
    -- :diffget touches only this line, even with a range of %.
    api.nvim_buf_set_lines(index, 2, 3, false, { 'new' })
    assert.equals(cp932('い\ngap\nnew\nう\n'), stage())
  end)

  it('preserves UTF-8 across an ASCII-only edit beside a CP932 file', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'あ', 'new', 'う' })
    load_index('あ\nold\nう\n', { 'あ', 'old', 'う' })
    api.nvim_buf_set_lines(index, 1, 2, false, { 'new' })
    assert.equals('あ\nnew\nう\n', stage())
  end)

  it('lets a full working copy replace a matching hunk restored from the commit', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local japanese = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new', 'あ', '日本' })
    load_index(cp932 .. '\nx\n', { cp932, 'x' }, { cp932, japanese, 'base' })
    api.nvim_buf_set_lines(index, 1, 1, false, { '日本' })
    show_comparison()
    assert.equals('new\nあ\n日本\n', stage({ 'new', 'あ', '日本' }))
  end)

  it('allows a complete commit restore after taking a matching working hunk', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local added = vim.iconv('追加', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'あ', '追加', 'x', 'tail' })
    load_index(cp932 .. '\nx\n', { cp932, 'x' })
    api.nvim_buf_set_lines(index, 1, 1, false, { '追加' })
    prepare_index({ cp932, added, 'base' })
    api.nvim_buf_set_lines(index, 0, -1, false, { 'あ', '追加', 'base' })
    show_comparison()
    assert.equals(cp932 .. '\n' .. added .. '\nbase\n', stage())
  end)

  it('preserves the index encoding when the final edit restores the original text', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local original = cp932 .. '\r\nold\r\n'
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'あ', 'old' })
    load_index(original, { cp932, 'old' })
    api.nvim_buf_set_lines(index, 1, 2, false, { 'temporary' })
    api.nvim_buf_set_lines(index, 1, 2, false, { 'old' })
    assert.is_true(vim.bo[index].modified)
    assert.equals(original, stage())
  end)

  it('refuses a full conversion if its source was reloaded after switching panes', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local original = cp932 .. '\nold\n'
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new', 'あ' })
    load_index(original, { cp932, 'old' })
    api.nvim_buf_set_lines(index, 0, -1, false, { 'new', 'あ' })
    prepare_index({ cp932, 'base' })
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new', 'い' })
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('source changed', err)
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('keeps the canonical UTF-8 index when Git converts a changed working file', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new', 'あ' })
    load_index('あ\nold\n', { 'あ', 'old' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    api.nvim_buf_set_lines(index, 0, -1, false, { 'new', 'あ' })
    prepare_index({ 'あ', 'base' })
    api.nvim_buf_set_lines(working, 0, -1, false, { 'newer', 'あ' })
    assert.equals('new\nあ\n', stage())
  end)

  it('rejects a partial CP932 write when Git now requires a UTF-8 index', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    local original = cp932 .. '\nold\nrest\n'
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'new', 'other' })
    load_index(original, { cp932, 'old', 'rest' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    api.nvim_buf_set_lines(index, 1, 2, false, { 'new' })
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
    -- A complete copy can safely use Git's canonical encoding.
    assert.equals('日本\nnew\nother\n', stage({ '日本', 'new', 'other' }))
  end)

  it('refuses to re-encode untouched lines when undo follows a new Git conversion rule', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'new', 'other' })
    load_index(cp932 .. '\nold\n', { cp932, 'old' })
    api.nvim_buf_set_lines(index, 1, 2, false, { 'new' })
    local saved = cp932 .. '\nnew\n'
    assert.equals(saved, stage())
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    navigate('undo')
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals(saved, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  local function copy_commit_hunk(levels)
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
    load_index('rest\n', { 'rest' }, { cp932, 'rest' })
    vim.bo[index].undolevels = levels
    api.nvim_buf_set_lines(index, 0, 0, false, api.nvim_buf_get_lines(base, 0, 1, false))
    show_comparison()
    return cp932
  end

  it('keeps the commit hunk encoding across a switch with undo disabled', function()
    local cp932 = copy_commit_hunk(-1)
    assert.equals(cp932 .. '\nrest\n', stage())
  end)

  it('keeps a hunk after an ASCII edit prunes its undo entry', function()
    local cp932 = copy_commit_hunk(0)
    vim.bo[index].undolevels = 0 -- Start the next undo block.
    api.nvim_buf_set_lines(index, 1, 2, false, { 'new' })
    assert.equals(cp932 .. '\nnew\n', stage())
  end)

  it('keeps a pruned hunk when undo removes only the later ASCII edit', function()
    local cp932 = copy_commit_hunk(0)
    vim.bo[index].undolevels = 0
    api.nvim_buf_set_lines(index, 1, 2, false, { 'new' })
    show_comparison(base)
    show_comparison()
    navigate('undo')
    assert.equals(cp932 .. '\nrest\n', stage())
  end)

  it('keeps a redone hunk when newer edits prune it before the next write', function()
    local cp932 = copy_commit_hunk(1)
    navigate('undo')
    navigate('redo')
    for _, line in ipairs({ 'one', 'two' }) do
      vim.bo[index].undolevels = 1
      api.nvim_buf_set_lines(index, 1, 2, false, { line })
    end
    assert.equals(cp932 .. '\ntwo\n', stage())
  end)

  it('keeps the copied encoding across two undos after a comparison switch', function()
    local cp932 = copy_commit_hunk(1)
    for _, line in ipairs({ 'one', 'two' }) do
      vim.bo[index].undolevels = 1
      api.nvim_buf_set_lines(index, 1, 2, false, { line })
    end
    -- The switch sees both edits together. The original copy has been pruned.
    show_comparison(base)
    show_comparison()
    navigate('undo')
    navigate('undo')
    assert.equals(cp932 .. '\nrest\n', stage())
  end)

  it('uses the new source when a fresh copy prunes an undone hunk', function()
    copy_commit_hunk(0)
    navigate('undo')
    assert.is_false(vim.bo[index].modified)
    api.nvim_buf_set_lines(working, 0, 1, false, { '日本' })
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    assert.equals('日本\nrest\n', stage())
  end)

  it('recognizes a complete replacement with undo disabled', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'あ', 'new' })
    load_index(cp932 .. '\nold\n', { cp932, 'old' }, { cp932, 'base' })
    vim.bo[index].undolevels = -1
    api.nvim_buf_set_lines(index, 1, 2, false, { 'base' })
    show_comparison()
    assert.equals('あ\nnew\n', stage({ 'あ', 'new' }))
  end)

  it('refuses incompatible hunks even with undo disabled', function()
    copy_commit_hunk(-1)
    api.nvim_buf_set_lines(index, 1, 1, false, { '追加' })
    local ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('cannot combine', err)
    assert.equals('rest\n', git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('can take a CP932 hunk after restoring an ASCII line in the staged comparison', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'one', '追加', 'kept' })
    load_index('one\nkept\n', { 'one', 'kept' }, { 'one', 'keep' })
    api.nvim_buf_set_lines(index, 1, 2, false, { 'keep' })
    prepare_index()
    api.nvim_buf_set_lines(index, 1, 1, false, { '追加' })
    assert.equals(vim.iconv('one\n追加\nkeep\n', 'utf-8', 'cp932'), stage())
  end)

  it(
    'uses the original source for a pending non-ASCII hunk, then follows the current view',
    function()
      vim.bo[working].fileencoding = 'cp932'
      api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
      load_index('rest\n', { 'rest' }, { '日本', 'rest' })
      api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
      prepare_index()
      assert.equals('日本\nrest\n', stage())
      assert.equals(vim.iconv('追加\nrest\n', 'utf-8', 'cp932'), stage({ '追加', 'rest' }))
    end
  )

  it('keeps the first hunk editable and refuses a partial conversion on the next write', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
    load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    prepare_index()
    local ok, err = pcall(stage, { '日本', '追加', 'rest' })
    assert.is_false(ok)
    assert.matches('cannot combine', err)
    assert.equals('rest\n', git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
    show_comparison(base)
    assert.is_false(pcall(stage))
    assert.equals('日本\nrest\n', stage({ '日本', 'rest' }))
    show_comparison()
    api.nvim_buf_set_lines(index, 1, 1, false, { '追加' })
    ok, err = pcall(stage)
    assert.is_false(ok)
    assert.matches('partial change', err)
    assert.equals('日本\nrest\n', git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('forgets an undone hunk from a closed comparison before the next transfer', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
    load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    api.nvim_buf_call(index, function()
      vim.cmd([[call append(0, '日本')]])
    end)
    show_comparison()
    api.nvim_buf_delete(base, { force = true })
    base = nil
    api.nvim_buf_call(index, function()
      vim.cmd('silent undo')
    end)
    assert.is_false(vim.bo[index].modified)
    assert.equals(vim.iconv('追加\nrest\n', 'utf-8', 'cp932'), stage({ '追加', 'rest' }))
  end)

  it('allows text from both comparisons when they use the same encoding', function()
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
    load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    prepare_index()
    api.nvim_buf_set_lines(index, 1, 1, false, { '追加' })
    show_comparison(base)
    assert.equals('日本\n追加\nrest\n', stage())
  end)

  it('rechecks Git conversion before writing an explicitly selected CP932 pane', function()
    load_index('¢\nold\n', { '¢', 'old' })
    select_cp932()
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    local ok, err = pcall(stage, { 'ﾂ｢', '追加' })
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals('¢\nold\n', git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it('leaves both panes unchanged when the commit cannot be read as CP932', function()
    load_index('¢\n', { '¢' }, { 'あ' })
    expect_refusal('losslessly')
    assert.same({ 'あ' }, api.nvim_buf_get_lines(base, 0, -1, false))
    assert.same({ '¢' }, api.nvim_buf_get_lines(index, 0, -1, false))
    assert.equals('¢\n', stage())
  end)

  it('respects Git working-tree-encoding even if the CP932 reading also matches', function()
    local bytes = '\194\162'
    load_index(bytes .. '\nold\n', { bytes, 'old' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { vim.iconv(bytes, 'cp932', 'utf-8'), '追加' })
    local ctx = { path = path, toplevel = repo, symbol = 'a' }
    require('features.diffview_files').prepare(index, ctx, { adapter = adapter })
    expect_refusal('working%-tree%-encoding')
    assert.equals(bytes, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(bytes .. '\n追加\n', stage({ bytes, '追加' }))
  end)

  it('still refuses partial conversion of genuine UTF-8 that round-trips as CP932', function()
    local original = '日本\nold\nkeep\n'
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', '追加', 'later' })
    load_index(original, { '日本', 'old', 'keep' })
    assert.equals('日本', api.nvim_buf_get_lines(index, 0, 1, false)[1])
    local ok, err = pcall(stage, { '日本', '追加', 'keep' })
    assert.is_false(ok)
    assert.matches('whole file', err)
    assert.equals(original, git('show', ':' .. path))
  end)

  it('preserves the mode of a literal filename that also matches another path', function()
    path = '[1].txt'
    vim.fn.writefile({ 'other' }, repo .. '/1.txt')
    git('add', '--chmod=+x', '1.txt')
    load_index('old\n', { 'old' })
    assert.equals('new\n', stage({ 'new' }))
    assert.matches('^100644 ', git('--literal-pathspecs', 'ls-files', '--stage', '--', path))
    assert.matches('^100755 ', git('ls-files', '--stage', '1.txt'))
    assert.equals('other\n', git('show', ':1.txt'))
  end)

  it('writes a filename starting with a dash', function()
    path = '-dash.txt'
    load_index('old\n', { 'old' })
    assert.equals('new\n', stage({ 'new' }))
  end)

  if vim.fn.has('win32') == 0 then
    it('treats quotes as part of the filename in the index', function()
      path = '"quoted".txt'
      load_index('old\n', { 'old' })
      assert.equals('new\n', stage({ 'new' }))
      assert.equals(path .. '\0', git('ls-files', '-z'))
    end)
  end

  for _, eol in ipairs({ '\n', '\r\n' }) do
    it(
      'preserves a BOM and missing final newline with ' .. (eol == '\n' and 'LF' or 'CRLF'),
      function()
        local bom = '\239\187\191'
        load_index(bom .. 'one' .. eol .. 'end', { bom .. 'one', 'end' })
        assert.equals(bom .. 'two' .. eol .. 'end', stage({ 'two', 'end' }))
      end
    )
  end

  for _, autocrlf in ipairs({ 'input', 'true' }) do
    it('preserves CRLF already in the index with core.autocrlf=' .. autocrlf, function()
      load_index('one\r\ntwo\r\n', { 'one', 'two' })
      git('config', 'core.autocrlf', autocrlf)
      assert.equals('edit\r\ntwo\r\n', stage({ 'edit', 'two' }))
    end)
  end

  it('follows a complete UTF-8 to CP932 conversion made while the diff is open', function()
    load_index('日本語\n', { '日本語' })
    vim.bo[working].fileencoding = 'cp932'
    local lines = { '日本語', '追加' }
    api.nvim_buf_set_lines(working, 0, -1, false, lines)
    assert.equals(vim.iconv('日本語\n追加\n', 'utf-8', 'cp932'), stage(lines))
    -- A second write in the new encoding can stage just one hunk again.
    api.nvim_buf_set_lines(working, 0, -1, false, { '一', '二' })
    assert.equals(vim.iconv('一\n追加\n', 'utf-8', 'cp932'), stage({ '一', '追加' }))
  end)

  it('keeps canonical UTF-8 when Git converts the working file', function()
    load_index('日本語\n', { '日本語' })
    vim.bo[working].fileencoding = 'cp932'
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    assert.equals('日本語\n追加\n', stage({ '日本語', '追加' }))
  end)

  it('takes the commit encoding when restoring the last Japanese line', function()
    local sjis = vim.iconv('日本語', 'utf-8', 'cp932')
    load_index('rest\n', { 'rest' }, { sjis, 'rest' })
    assert.equals(sjis .. '\nrest\n', stage({ '日本語', 'rest' }))
  end)

  it('restores the original CP932 bytes when undo crosses a write', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'rest' })
    load_index(cp932 .. '\nrest\n', { cp932, 'rest' })
    api.nvim_buf_set_lines(index, 0, 1, false, {})
    assert.equals('rest\n', stage())
    navigate('undo')
    assert.equals(cp932 .. '\nrest\n', stage())
    navigate('redo')
    assert.equals('rest\n', stage())
  end)

  it('restores a previously written UTF-8 change beside a CP932 working file', function()
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { 'new' })
    load_index('日本\nold\n', { '日本', 'old' })
    api.nvim_buf_set_lines(index, 1, 2, false, { 'new' })
    assert.equals('日本\nnew\n', stage())
    -- Start a separate undo block, just as two interactive commands would.
    vim.bo[index].undolevels = vim.bo[index].undolevels
    api.nvim_buf_set_lines(index, 0, 1, false, {})
    assert.equals('new\n', stage())
    navigate('undo')
    assert.equals('日本\nnew\n', stage())
  end)

  -- Delete a UTF-8 line and copy the same text back from the CP932 working file.
  local function revisit_identical_text()
    local cp932 = vim.iconv('日本\nrest\n', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'rest' })
    load_index('日本\nrest\n', { '日本', 'rest' })
    api.nvim_buf_set_lines(index, 0, 1, false, {})
    assert.equals('rest\n', stage())
    vim.bo[index].undolevels = vim.bo[index].undolevels
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    assert.equals(cp932, stage())
    navigate('undo 0')
    assert.same({ '日本', 'rest' }, api.nvim_buf_get_lines(index, 0, -1, false))
    return cp932
  end

  it('keeps the current bytes on an unchanged write and the original bytes for undo', function()
    local cp932 = revisit_identical_text()
    assert.equals(cp932, stage())
    navigate('redo')
    assert.equals('rest\n', stage())
    navigate('undo')
    assert.equals('日本\nrest\n', stage())
  end)

  it('restores the bytes removed by a new deletion from the same undo point', function()
    local cp932 = revisit_identical_text()
    assert.equals(cp932, stage())
    api.nvim_buf_set_lines(index, 0, 1, false, {})
    assert.equals('rest\n', stage())
    navigate('undo')
    assert.equals(cp932, stage())
  end)

  it('leaves Japanese text untouched when undoing a new ASCII edit', function()
    local cp932 = revisit_identical_text()
    api.nvim_buf_set_lines(index, 1, 2, false, { 'edit' })
    assert.equals(vim.iconv('日本\nedit\n', 'utf-8', 'cp932'), stage())
    navigate('undo')
    assert.equals(cp932, stage())
  end)

  it('keeps the original encoding of a saved edit for redo', function()
    local cp932 = vim.iconv('日本\nrest\n', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '日本', 'rest' })
    load_index('rest\n', { 'rest' })
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    assert.equals('日本\nrest\n', stage())
    local first = vim.fn.undotree(index).seq_cur
    vim.bo[index].undolevels = vim.bo[index].undolevels
    api.nvim_buf_set_lines(index, 0, 1, false, {})
    assert.equals('rest\n', stage())
    vim.bo[working].fileencoding = 'cp932'
    vim.bo[index].undolevels = vim.bo[index].undolevels
    api.nvim_buf_set_lines(index, 0, 0, false, { '日本' })
    assert.equals(cp932, stage())
    navigate('undo ' .. first)
    assert.equals(cp932, stage())
    navigate('undo 0')
    assert.equals('rest\n', stage())
    navigate('redo')
    assert.equals('日本\nrest\n', stage())
  end)

  it('does not reuse the initial encoding after undo history is pruned', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'rest' })
    load_index(cp932 .. '\nrest\n', { cp932, 'rest' })
    for _, text in ipairs({ '追加', 'one', 'two' }) do
      vim.bo[index].undolevels = 1
      api.nvim_buf_set_lines(index, 0, 1, false, { text })
    end
    assert.equals('two\nrest\n', stage())
    navigate('undo')
    navigate('undo')
    assert.equals('追加\nrest\n', stage())
  end)

  it('restores one of two deleted CP932 hunks without converting it to UTF-8', function()
    local first = vim.iconv('一つ目の行です', 'utf-8', 'cp932')
    local last = vim.iconv('二つ目の行です', 'utf-8', 'cp932')
    load_index('between\n', { 'between' }, { first, 'between', last })
    assert.equals(first .. '\nbetween\n', stage({ '一つ目の行です', 'between' }))
  end)

  it('rejects unrepresentable text in a CP932 hunk', function()
    local original = vim.iconv('日本語\n', 'utf-8', 'cp932')
    vim.bo[working].fileencoding = 'cp932'
    load_index(original, { original:sub(1, -2) })
    local ok, err = pcall(stage, { '日本語', 'Đồ án' })
    assert.is_false(ok)
    assert.matches('CP932', err)
    assert.equals(original, git('show', ':' .. path))
    assert.is_true(vim.bo[index].modified)
  end)

  it(
    'refuses a partial encoding conversion without changing the index or discarding the edit',
    function()
      local original = '日本語\nunchanged\n'
      load_index(original, { '日本語', 'unchanged' })
      vim.bo[working].fileencoding = 'cp932'
      api.nvim_buf_set_lines(working, 0, -1, false, { '追加', 'different' })
      local ok, err = pcall(stage, { '追加', 'unchanged' })
      assert.is_false(ok)
      assert.matches('whole file', err)
      assert.equals(original, git('show', ':' .. path))
      assert.is_true(vim.bo[index].modified)
    end
  )
end)
