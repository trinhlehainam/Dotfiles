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
    git('init', '-q')
    git('config', 'core.autocrlf', 'false')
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

  local function load_index(bytes, lines, commit_lines)
    if commit_lines then
      base = api.nvim_create_buf(false, true)
      api.nvim_buf_set_lines(base, 0, -1, false, commit_lines)
      vim.bo[base].modified = false
      vim.bo[base].modifiable = false
      require('features.diffview_files').prepare(base)
    end
    api.nvim_buf_set_name(working, repo .. '/' .. path)
    api.nvim_buf_set_name(index, 'diffview://repo/:0:/' .. path)
    local file = assert(io.open(repo .. '/' .. path, 'wb'))
    file:write(bytes)
    file:close()
    git('--literal-pathspecs', 'add', '--', path)
    api.nvim_buf_set_lines(index, 0, -1, false, lines)
    vim.bo[index].modified = false
    local view = { adapter = adapter, cur_layout = { a = { file = { bufnr = base } } } }
    local ctx = { path = path, toplevel = repo, symbol = base and 'b' or 'a' }
    require('features.diffview_files').prepare(index, ctx, view)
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

  it('stages just one CP932 hunk when unchanged bytes are also valid UTF-8', function()
    -- C2 A2 represents two half-width characters in CP932 and a cent sign in UTF-8.
    local bytes = '\194\162'
    local halfwidth = vim.iconv(bytes, 'cp932', 'utf-8')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { halfwidth, '追加', 'later' })
    load_index(bytes .. '\nold\nkeep\n', { bytes, 'old', 'keep' })
    assert.equals(halfwidth, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(bytes .. '\nold\nkeep\n', stage())
    assert.equals(
      bytes .. '\n' .. vim.iconv('追加', 'utf-8', 'cp932') .. '\nkeep\n',
      stage({ halfwidth, '追加', 'keep' })
    )
  end)

  it('recognizes ambiguous CP932 when the working pane opens after the index', function()
    local bytes = '\194\162'
    local halfwidth = vim.iconv(bytes, 'cp932', 'utf-8')
    load_index(bytes .. '\nold\nkeep\n', { bytes, 'old', 'keep' })
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { halfwidth, 'edit', 'later' })
    local ctx = { path = path, toplevel = repo, symbol = 'a' }
    require('features.diffview_files').prepare(index, ctx, { adapter = adapter })
    assert.equals(halfwidth, api.nvim_buf_get_lines(index, 0, 1, false)[1])
    assert.equals(bytes .. '\nedit\nkeep\n', stage({ halfwidth, 'edit', 'keep' }))
  end)

  it('respects Git working-tree-encoding even if the CP932 reading also matches', function()
    local bytes = '\194\162'
    load_index(bytes .. '\nold\n', { bytes, 'old' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, repo .. '/.gitattributes')
    vim.bo[working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(working, 0, -1, false, { vim.iconv(bytes, 'cp932', 'utf-8'), '追加' })
    local ctx = { path = path, toplevel = repo, symbol = 'a' }
    require('features.diffview_files').prepare(index, ctx, { adapter = adapter })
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

  it('restores the encoding when undoing deletion of the last Japanese line', function()
    local sjis = vim.iconv('日本語', 'utf-8', 'cp932')
    load_index('rest\n', { 'rest' }, { sjis, 'rest' })
    assert.equals(sjis .. '\nrest\n', stage({ '日本語', 'rest' }))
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
