local api = vim.api
local fixture = require('diffview_fixture')

describe('Diffview index writes', function()
  local diff

  before_each(function()
    diff = fixture.new()
  end)

  after_each(function()
    diff.close()
  end)

  it('keeps the UTF-8 BOM on ASCII writes next to a Shift-JIS working file', function()
    local bom = '\239\187\191'
    vim.bo[diff.working].fileencoding = 'sjis'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'edit', '追加' })
    diff.load_index(bom .. 'one\n', { bom .. 'one' })
    assert.equals(bom .. 'one\n', diff.stage())
    assert.equals(bom .. 'edit\n', diff.stage({ 'edit' }))
  end)

  it('opens and stages CP932 text that cannot be probed through UTF-16', function()
    local text = '日本語の説明'
    local bytes = vim.iconv(text, 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'cp932'
    diff.load_index(bytes .. '\nold\n', { bytes, 'old' })
    assert.equals(text, api.nvim_buf_get_lines(diff.index, 0, 1, false)[1])
    assert.equals(bytes .. '\nnew\n', diff.stage({ text, 'new' }))
  end)

  it('refuses to drop an index BOM when a hunk adds CP932 text', function()
    local original = '\239\187\191one\n'
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'later' })
    diff.load_index(original, { original:sub(1, -2) })
    local ok, err = pcall(diff.stage, { '追加' })
    assert.is_false(ok)
    assert.matches('BOM', err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('restores the first hunk from the commit pane with exactly one BOM', function()
    local bom = '\239\187\191'
    diff.load_index(
      bom .. 'new\nunchanged\n',
      { bom .. 'new', 'unchanged' },
      { bom .. 'old', 'unchanged' }
    )
    -- :diffget copies text, not the source pane's buffer options.
    local first = api.nvim_buf_get_lines(diff.base, 0, 1, false)[1]
    assert.is_false(vim.bo[diff.base].modifiable)
    assert.equals(bom .. 'old\nunchanged\n', diff.stage({ first, 'unchanged' }))
  end)

  local function select_cp932()
    api.nvim_buf_call(diff.index, function()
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
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'Currency: ﾂ｢', '追加' })
    diff.load_index(original, { first, 'old' })
    -- Transfer only the second line, leaving the displayed currency line alone.
    local shown = api.nvim_buf_get_lines(diff.index, 0, 1, false)[1]
    local ok, err = pcall(diff.stage, { shown, '追加' })
    assert.is_false(ok)
    assert.matches('DiffviewIndexCP932', err)
    assert.equals(first, shown)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
    expect_refusal('edited')
    assert.same({ first, '追加' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
  end)

  it('keeps the staged encoding for an ASCII edit beside ambiguous bytes', function()
    local first = 'Currency: ¢'
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'Currency: ﾂ｢', 'edit', '追加' })
    diff.load_index(first .. '\nold\nkeep\n', { first, 'old', 'keep' })
    assert.equals(first .. '\nedit\nkeep\n', diff.stage({ first, 'edit', 'keep' }))
    assert.equals('utf-8', vim.bo[diff.index].fileencoding)
  end)

  it('stages just one hunk after explicitly reading ambiguous bytes as CP932', function()
    -- C2 A2 represents two half-width characters in CP932 and a cent sign in UTF-8.
    local bytes = '\194\162'
    local halfwidth = vim.iconv(bytes, 'cp932', 'utf-8')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { halfwidth, '追加', 'later' })
    diff.load_index(bytes .. '\nold\nkeep\n', { bytes, 'old', 'keep' })
    assert.equals('utf-8', vim.bo[diff.index].fileencoding)
    select_cp932()
    assert.is_false(vim.bo[diff.index].modified)
    assert.equals('cp932', vim.bo[diff.index].fileencoding)
    assert.equals(halfwidth, api.nvim_buf_get_lines(diff.index, 0, 1, false)[1])
    assert.equals(bytes .. '\nold\nkeep\n', diff.stage())
    assert.equals(
      bytes .. '\n' .. vim.iconv('追加', 'utf-8', 'cp932') .. '\nkeep\n',
      diff.stage({ halfwidth, '追加', 'keep' })
    )
  end)

  it('keeps an explicit choice when the working pane opens after the index', function()
    local bytes = '\194\162'
    local halfwidth = vim.iconv(bytes, 'cp932', 'utf-8')
    diff.load_index(bytes .. '\nold\nkeep\n', { bytes, 'old', 'keep' })
    select_cp932()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { halfwidth, 'edit', 'later' })
    diff.show_comparison()
    assert.equals(halfwidth, api.nvim_buf_get_lines(diff.index, 0, 1, false)[1])
    assert.equals(bytes .. '\nedit\nkeep\n', diff.stage({ halfwidth, 'edit', 'keep' }))
  end)

  it('asks for an explicit working-file reload without touching unsaved text', function()
    diff.load_index('¢\nold\n', { '¢', 'old' })
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'unsaved' })
    expect_refusal('edit %++enc=cp932')
    assert.is_true(vim.bo[diff.working].modified)
    assert.equals('utf-8', vim.bo[diff.working].fileencoding)
    assert.same({ '日本', 'unsaved' }, api.nvim_buf_get_lines(diff.working, 0, -1, false))
    assert.same({ '¢', 'old' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))

    -- The same bytes after the user reloads with ++enc=cp932.
    local decoded = vim.iconv('日本', 'cp932', 'utf-8')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { decoded, 'later' })
    select_cp932()
    assert.equals('日本\nold\n', diff.stage({ decoded, 'old' }))
  end)

  it('checks the working reading again before staging an explicitly selected hunk', function()
    local original = '¢\nold\n'
    diff.load_index(original, { '¢', 'old' })
    select_cp932()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'later' })
    local ok, err = pcall(diff.stage, { '日本', 'old' })
    assert.is_false(ok)
    assert.matches('working pane', err)
    -- Reloading the source cannot fix the text already copied to the index.
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    assert.is_false(pcall(diff.stage))
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('rejects a working hunk copied before a reload even without a first write', function()
    local original = '¢\nold\n'
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'later' })
    diff.load_index(original, { '¢', 'old' }, { '¢', 'previous' })
    select_cp932()
    diff.prepare_index()
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { '日本' })
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('working pane', err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('checks a working reload even when the index reading is automatic', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本' })
    diff.load_index('old\n', { 'old' })
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { '日本' })
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('reading changed', err)
    assert.equals('old\n', diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('allows a valid CP932 restore after just visiting an incompatible working pane', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本' })
    local bytes = vim.iconv('追加', 'utf-8', 'cp932')
    diff.load_index('¢\n', { '¢' }, { bytes })
    select_cp932()
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { '追加' })
    diff.show_comparison()
    diff.show_comparison(diff.base)
    assert.equals(bytes .. '\n', diff.stage())
  end)

  it(
    'can still edit an ASCII line when the working reading changes after CP932 selection',
    function()
      vim.bo[diff.working].fileencoding = 'cp932'
      diff.load_index('¢\nold\n', { '¢', 'old' })
      select_cp932()
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'keep' })
      api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'keep' })
      assert.equals('¢\nkeep\n', diff.stage())
    end
  )

  it('does not allow a CP932 override on a UTF-8 BOM', function()
    local first = '\239\187\191¢'
    vim.bo[diff.working].fileencoding = 'cp932'
    diff.load_index(first .. '\n', { first })
    expect_refusal('UTF%-8')
    assert.equals(first .. '\n', diff.stage())
  end)

  it('restores the original bytes from a commit read in the same encoding as the index', function()
    -- The UTF-8 bytes for 日本 also form the CP932 string 譌･譛ｬ.
    local first = '日本'
    -- The working file can be open in another window with the default reading.
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '¢', 'new' })
    diff.load_index('¢\nnew\n', { '¢', 'new' }, { first, 'old' })
    select_cp932()
    local restored = api.nvim_buf_get_lines(diff.base, 0, 1, false)[1]
    assert.equals(vim.iconv(first, 'cp932', 'utf-8'), restored)
    assert.is_false(vim.bo[diff.base].modifiable)
    assert.equals(first .. '\nnew\n', diff.stage({ restored, 'new' }))
  end)

  it('uses the same CP932 reading when a cached comparison reuses the index pane', function()
    local original = '日本\nold\nkept\n'
    diff.load_index(original, { '日本', 'old', 'kept' })
    select_cp932()
    diff.prepare_index({ '日本', 'old', 'keep' })
    local first = api.nvim_buf_get_lines(diff.base, 0, 1, false)[1]
    assert.equals(vim.iconv('日本', 'cp932', 'utf-8'), first)
    assert.equals(first, api.nvim_buf_get_lines(diff.index, 0, 1, false)[1])
    assert.equals(original, diff.stage({ first, 'old', 'kept' }))
  end)

  it('preserves pending edits when the commit pane opens after CP932 selection', function()
    diff.load_index('日本\nold\n', { '日本', 'old' })
    select_cp932()
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'edit' })
    diff.prepare_index({ '日本', 'previous' })
    local first = api.nvim_buf_get_lines(diff.base, 0, 1, false)[1]
    assert.equals(vim.iconv('日本', 'cp932', 'utf-8'), first)
    assert.same({ first, 'edit' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    assert.is_true(vim.bo[diff.index].modified)
    assert.equals('日本\nedit\n', diff.stage())
  end)

  it('blocks a transfer if the newly attached commit cannot be read as CP932', function()
    local original = '¢\nold\n'
    diff.load_index(original, { '¢', 'old' })
    select_cp932()
    expect_refusal('losslessly', function()
      diff.prepare_index({ 'あ', 'previous' })
    end)
    assert.same({ 'あ', 'previous' }, api.nvim_buf_get_lines(diff.base, 0, -1, false))
    local ok, err = pcall(diff.stage, { 'あ', 'old' })
    assert.is_false(ok)
    assert.matches('commit', err)
    diff.prepare_index()
    assert.is_false(pcall(diff.stage))
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('checks the source of pending edits before switching back to the working diff', function()
    local original = '¢\nold\n'
    diff.load_index(original, { '¢', 'old' })
    vim.bo[diff.working].fileencoding = 'cp932'
    select_cp932()
    expect_refusal('losslessly', function()
      diff.prepare_index({ 'あ', 'previous' })
    end)
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { 'あ' })
    diff.prepare_index()
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('commit', err)
    assert.same({ 'あ', 'old' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    assert.equals(original, diff.git('show', ':' .. diff.path))
  end)

  it('refuses a partial change from a differently encoded commit', function()
    local bytes = vim.iconv('日本語', 'utf-8', 'cp932')
    diff.load_index(bytes .. '\nnew\n', { bytes, 'new' }, { '日本', 'old' })
    local ok, err = pcall(diff.stage, { '日本', 'new' })
    assert.is_false(ok)
    assert.matches('DiffviewIndexCP932', err)
    assert.equals(bytes .. '\nnew\n', diff.git('show', ':' .. diff.path))
  end)

  it('can explicitly read an ambiguous commit when the index is already CP932', function()
    local bytes = vim.iconv('日本語', 'utf-8', 'cp932')
    diff.load_index(bytes .. '\nnew\n', { bytes, 'new' }, { '日本', 'old' })
    select_cp932()
    local restored = api.nvim_buf_get_lines(diff.base, 0, 1, false)[1]
    assert.equals('日本\nnew\n', diff.stage({ restored, 'new' }))
  end)

  it('uses the commit reading for a cached restore with a CP932 working file', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あと' })
    diff.load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    assert.equals('日本\nrest\n', diff.stage({ '日本', 'rest' }))
  end)

  it('rechecks Git conversion before writing an explicitly selected CP932 pane', function()
    diff.load_index('¢\nold\n', { '¢', 'old' })
    select_cp932()
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    local ok, err = pcall(diff.stage, { 'ﾂ｢', '追加' })
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals('¢\nold\n', diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('leaves both panes unchanged when the commit cannot be read as CP932', function()
    diff.load_index('¢\n', { '¢' }, { 'あ' })
    expect_refusal('losslessly')
    assert.same({ 'あ' }, api.nvim_buf_get_lines(diff.base, 0, -1, false))
    assert.same({ '¢' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    assert.equals('¢\n', diff.stage())
  end)

  it('does not undo to an earlier reading after CP932 is selected', function()
    local bytes = '\206\169' -- Omega in UTF-8, two halfwidth letters in CP932.
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'old' })
    diff.load_index(bytes .. '\nold\n', { bytes, 'old' })
    local function select_and_undo()
      local lines = api.nvim_buf_get_lines(diff.index, 0, -1, false)
      select_cp932()
      diff.navigate('undo')
      assert.same(lines, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    end
    -- The index now has no Japanese text, then CP932 text.
    assert.equals('old\n', diff.stage({ 'old' }))
    select_and_undo()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    assert.equals(cp932 .. '\nold\n', diff.stage({ '日本', 'old' }))
    select_and_undo()
    assert.equals(cp932 .. '\nold\n', diff.stage())
  end)

  it('respects Git working-tree-encoding even if the CP932 reading also matches', function()
    local bytes = '\194\162'
    diff.load_index(bytes .. '\nold\n', { bytes, 'old' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(
      diff.working,
      0,
      -1,
      false,
      { vim.iconv(bytes, 'cp932', 'utf-8'), '追加' }
    )
    diff.show_comparison()
    expect_refusal('working%-tree%-encoding')
    assert.equals(bytes, api.nvim_buf_get_lines(diff.index, 0, 1, false)[1])
    assert.equals(bytes .. '\n追加\n', diff.stage({ bytes, '追加' }))
  end)

  it('still refuses partial conversion of genuine UTF-8 that round-trips as CP932', function()
    local original = '日本\nold\nkeep\n'
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', '追加', 'later' })
    diff.load_index(original, { '日本', 'old', 'keep' })
    assert.equals('日本', api.nvim_buf_get_lines(diff.index, 0, 1, false)[1])
    local ok, err = pcall(diff.stage, { '日本', '追加', 'keep' })
    assert.is_false(ok)
    assert.matches('whole file', err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
  end)

  it('preserves the mode of a literal filename that also matches another path', function()
    diff.path = '[1].txt'
    vim.fn.writefile({ 'other' }, diff.repo .. '/1.txt')
    diff.git('add', '--chmod=+x', '1.txt')
    diff.load_index('old\n', { 'old' })
    assert.equals('new\n', diff.stage({ 'new' }))
    assert.matches(
      '^100644 ',
      diff.git('--literal-pathspecs', 'ls-files', '--stage', '--', diff.path)
    )
    assert.matches('^100755 ', diff.git('ls-files', '--stage', '1.txt'))
    assert.equals('other\n', diff.git('show', ':1.txt'))
  end)

  it('finds a working file whose name also matches another open file', function()
    diff.path = '[1].txt'
    local other = api.nvim_create_buf(true, false)
    api.nvim_buf_set_name(other, diff.repo .. '/1.txt')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'rest' })
    diff.load_index('old\nrest\n', { 'old', 'rest' })
    local ok, staged = pcall(diff.stage, { '日本', 'rest' })
    api.nvim_buf_delete(other, { force = true })
    assert.is_true(ok, staged)
    assert.equals(vim.iconv('日本', 'utf-8', 'cp932') .. '\nrest\n', staged)
  end)

  it('writes a filename starting with a dash', function()
    diff.path = '-dash.txt'
    diff.load_index('old\n', { 'old' })
    assert.equals('new\n', diff.stage({ 'new' }))
  end)

  if vim.fn.has('win32') == 0 then
    it('treats quotes as part of the filename in the index', function()
      diff.path = '"quoted".txt'
      diff.load_index('old\n', { 'old' })
      assert.equals('new\n', diff.stage({ 'new' }))
      assert.equals(diff.path .. '\0', diff.git('ls-files', '-z'))
    end)
  end

  for _, eol in ipairs({ '\n', '\r\n' }) do
    it(
      'preserves a BOM and missing final newline with ' .. (eol == '\n' and 'LF' or 'CRLF'),
      function()
        local bom = '\239\187\191'
        diff.load_index(bom .. 'one' .. eol .. 'end', { bom .. 'one', 'end' })
        assert.equals(bom .. 'two' .. eol .. 'end', diff.stage({ 'two', 'end' }))
      end
    )
  end

  for _, autocrlf in ipairs({ 'input', 'true' }) do
    it('preserves CRLF already in the index with core.autocrlf=' .. autocrlf, function()
      diff.load_index('one\r\ntwo\r\n', { 'one', 'two' })
      diff.git('config', 'core.autocrlf', autocrlf)
      assert.equals('edit\r\ntwo\r\n', diff.stage({ 'edit', 'two' }))
    end)
  end

  it('follows a complete UTF-8 to CP932 conversion made while the diff is open', function()
    diff.load_index('日本語\n', { '日本語' })
    vim.bo[diff.working].fileencoding = 'cp932'
    local lines = { '日本語', '追加' }
    api.nvim_buf_set_lines(diff.working, 0, -1, false, lines)
    assert.equals(vim.iconv('日本語\n追加\n', 'utf-8', 'cp932'), diff.stage(lines))
    -- A second write in the new encoding can stage just one hunk again.
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '一', '二' })
    assert.equals(vim.iconv('一\n追加\n', 'utf-8', 'cp932'), diff.stage({ '一', '追加' }))
  end)

  it('keeps canonical UTF-8 when Git converts the working file', function()
    diff.load_index('日本語\n', { '日本語' })
    vim.bo[diff.working].fileencoding = 'cp932'
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    assert.equals('日本語\n追加\n', diff.stage({ '日本語', '追加' }))
  end)

  it('takes the commit encoding when restoring the last Japanese line', function()
    local sjis = vim.iconv('日本語', 'utf-8', 'cp932')
    diff.load_index('rest\n', { 'rest' }, { sjis, 'rest' })
    assert.equals(sjis .. '\nrest\n', diff.stage({ '日本語', 'rest' }))
  end)

  it('restores one of two deleted CP932 hunks without converting it to UTF-8', function()
    local first = vim.iconv('一つ目の行です', 'utf-8', 'cp932')
    local last = vim.iconv('二つ目の行です', 'utf-8', 'cp932')
    diff.load_index('between\n', { 'between' }, { first, 'between', last })
    assert.equals(first .. '\nbetween\n', diff.stage({ '一つ目の行です', 'between' }))
  end)

  it('rejects unrepresentable text in a CP932 hunk', function()
    local original = vim.iconv('日本語\n', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'cp932'
    diff.load_index(original, { original:sub(1, -2) })
    local ok, err = pcall(diff.stage, { '日本語', 'Đồ án' })
    assert.is_false(ok)
    assert.matches('CP932', err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it(
    'refuses a partial encoding conversion without changing the index or discarding the edit',
    function()
      local original = '日本語\nunchanged\n'
      diff.load_index(original, { '日本語', 'unchanged' })
      vim.bo[diff.working].fileencoding = 'cp932'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'different' })
      local ok, err = pcall(diff.stage, { '追加', 'unchanged' })
      assert.is_false(ok)
      assert.matches('whole file', err)
      assert.equals(original, diff.git('show', ':' .. diff.path))
      assert.is_true(vim.bo[diff.index].modified)
    end
  )
end)
