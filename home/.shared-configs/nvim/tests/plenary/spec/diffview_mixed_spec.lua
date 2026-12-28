local api = vim.api
local fixture = require('diffview_fixture')

describe('Diffview mixed encodings', function()
  local diff

  before_each(function()
    diff = fixture.new()
  end)

  after_each(function()
    diff.close()
  end)

  local function cp932(text)
    return assert(vim.iconv(text, 'utf-8', 'cp932'))
  end

  local function identity(text)
    return text
  end

  local function refuses(message)
    local original = diff.git('show', ':' .. diff.path)
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches(message, err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end

  -- Both comparisons agree on the encoding. Only one matches the whole pane.
  for _, older in ipairs({ 'commit', 'working' }) do
    it('refuses a partial conversion that matches only the older ' .. older .. ' pane', function()
      local header = cp932('見出し')
      local original = header .. '\none\ntwo\n'
      local complete = { '見出し', '日本', '東京' }
      local longer = { '見出し', '日本', '東京', 'footer' }
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, older == 'commit' and longer or complete)
      diff.load_index(original, { header, 'one', 'two' }, older == 'commit' and complete or longer)
      if older == 'working' then
        diff.show_comparison()
      end
      diff.edit(1, 2, { '日本' })
      diff.show_comparison(older == 'working' and diff.base or nil)
      diff.edit(2, 3, { '東京' })
      refuses('partial change')
    end)
  end

  it(
    'refuses a commit copy redone after a switch and duplicated beside the line from Git',
    function()
      local japanese = cp932('日本')
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'working' })
      diff.load_index('日本\nrest\n', { '日本', 'rest' }, { japanese, 'head' })
      diff.edit(0, 0, { '日本' })
      diff.navigate('undo')
      diff.show_comparison()
      diff.navigate('redo')
      diff.normal('1Gyyp')
      diff.normal('3Gdd')
      refuses('partial change')
    end
  )

  it('refuses two commit copies after the matching line from Git is removed', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'working' })
    diff.load_index('日本\nrest\n', { '日本', 'rest' }, { japanese, 'head' })
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.normal('1Gyyp')
    diff.normal('3Gdd')
    refuses('partial change')
  end)

  it('refuses a duplicate when the working file supplies it in another encoding', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'old', '日本', 'footer' })
    diff.load_index(japanese .. '\nold\n', { japanese, 'old' })
    diff.edit(2, 2, { '日本' })
    refuses('partial change')
  end)

  it('duplicates a line from Git restored by undo after a comparison switch', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index(japanese .. '\nold\n', { japanese, 'old' })
    diff.normal('1Gdd')
    diff.prepare_index({ '別', 'head' })
    diff.navigate('undo')
    diff.normal('1Gyyp')
    assert.equals(japanese .. '\n' .. japanese .. '\nold\n', diff.stage())
  end)

  it('duplicates the nearest of two copies from different panes', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'new' })
    diff.load_index('one\ntwo\n', { 'one', 'two' }, { cp932('日本'), 'head' })
    diff.edit(0, 1, { '日本' })
    diff.show_comparison()
    diff.edit(1, 2, { '日本' })
    diff.show_comparison(diff.base)
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { 'edited' })
    diff.show_comparison()
    diff.normal('2Gyyp')
    diff.normal('1Gdd')
    assert.equals('日本\n日本\n', diff.stage())
  end)

  it('duplicates a line that was staged before its commit pane closed', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work' })
    diff.load_index('old\nrest\n', { 'old', 'rest' }, { japanese, 'rest' })
    diff.edit(0, 1, { '日本' })
    diff.show_comparison()
    assert.equals(japanese .. '\nrest\n', diff.stage())
    api.nvim_buf_delete(diff.base, { unload = true })
    diff.show_comparison()
    diff.normal('1Gyyp')
    assert.equals(japanese .. '\n' .. japanese .. '\nrest\n', diff.stage())
  end)

  it('follows a commit copy when the original is removed before switching', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work', 'other' })
    local original = cp932('日本')
    diff.load_index(original .. '\nold\n', { original, 'old' }, { 'head', '日本' })
    diff.edit(1, 2, { '日本' })
    diff.edit(0, 1, { 'head' })
    diff.show_comparison()
    diff.edit(0, 1, { 'work' })
    diff.normal('2Gyyp')
    refuses('partial change')
  end)

  it('duplicates a Git line after discarding the matching commit hunk', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work', 'other' })
    diff.load_index('日本\nold\n', { '日本', 'old' }, { cp932('日本'), 'head' })
    diff.edit(1, 1, { '日本' })
    diff.show_comparison()
    diff.edit(1, 2, { 'other' })
    diff.normal('1Gyyp')
    assert.equals('日本\n日本\nother\nold\n', diff.stage())
  end)

  it('refuses a commit copy duplicated after removing the matching Git line', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work' })
    diff.load_index('日本\nold\n', { '日本', 'old' }, { cp932('日本'), 'head' })
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.normal('2Gdd')
    diff.normal('1Gyyp')
    refuses('partial change')
  end)

  for _, case in ipairs({
    { sort = 'sort', remove = 2, expected = 'end\n' .. cp932('日本') .. '\n' },
    { sort = 'sort', remove = 3, expected = 'end\n日本\n' },
    { sort = 'sort!', remove = 1, expected = '日本\nend\n' },
    { sort = 'sort!', remove = 2, expected = cp932('日本') .. '\nend\n' },
    { sort = '1,2sort!', remove = 2, expected = cp932('日本') .. '\nend\n' },
  }) do
    it(
      'tracks equal lines through :' .. case.sort .. ' and deletion of row ' .. case.remove,
      function()
        vim.bo[diff.working].fileencoding = 'utf-8'
        api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'working' })
        diff.load_index('end\n', { 'end' }, { cp932('日本'), 'head' })
        diff.edit(0, 0, { '日本' })
        diff.show_comparison()
        diff.edit(0, 0, { '日本' })
        -- The working copy comes first. A reverse sort swaps the equal lines.
        diff.navigate(case.sort)
        diff.navigate(case.remove .. 'delete')
        assert.equals(case.expected, diff.stage())
      end
    )
  end

  it('does not treat a cut and paste as a new transfer from the older pane', function()
    local first = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', '大阪', 'work', 'end' })
    diff.load_index(first .. '\nend\n', { first, 'end' }, { '日本', '大阪', '東京', 'end' })
    diff.edit(1, 1, { '東京' })
    diff.show_comparison()
    diff.edit(2, 2, { '大阪' })
    diff.normal('2Gdd')
    diff.normal('2Gp')
    assert.same(
      { '日本', '大阪', '東京', 'end' },
      api.nvim_buf_get_lines(diff.index, 0, -1, false)
    )
    refuses('cannot convert a partial change')
  end)

  for _, switch in ipairs({ false, true }) do
    local when = switch and 'after switching' or 'in the same view'
    it('refuses a partial conversion from a single paste ' .. when, function()
      local header = cp932('見出し')
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '見出し', '東京', 'end' })
      diff.load_index(
        header .. '\none\ntwo\n',
        { header, 'one', 'two' },
        { '見出し', '東京', '日本' }
      )
      diff.edit(2, 3, { '日本' })
      diff.show_comparison()
      diff.edit(1, 2, { '東京' })
      diff.normal('2GVjd')
      diff.normal('p')
      if switch then
        diff.show_comparison(diff.base)
      end
      refuses('cannot convert a partial change')
    end)
  end

  it('keeps typed text beside an ASCII commit in the same encoding as a CP932 hunk', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '大阪', 'work' })
    local first = cp932('東京')
    diff.load_index(first .. '\nold\n', { first, 'old' })
    diff.edit(1, 1, { '大阪' })
    diff.prepare_index({ 'head' })
    diff.normal('Go漢字')
    assert.equals(cp932('東京\n大阪\nold\n漢字\n'), diff.stage())
  end)

  for _, pane in ipairs({ 'commit', 'working file' }) do
    it('refuses to reinterpret a UTF-8 hunk after typing beside an ASCII ' .. pane, function()
      local first = cp932('東京')
      local ascii, utf8 = { 'old' }, { '東京', '大阪', 'new' }
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, pane == 'commit' and utf8 or ascii)
      diff.load_index(first .. '\nold\n', { first, 'old' }, pane == 'commit' and ascii or utf8)
      if pane == 'commit' then
        diff.show_comparison()
      end
      diff.edit(1, 1, { '大阪' })
      diff.show_comparison(pane == 'commit' and diff.base or nil)
      diff.normal('Go漢字')
      refuses('cannot combine')
    end)
  end

  it('does not confuse newly typed text with lines removed from the working file', function()
    local first = cp932('東京')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '東京', 'one', '大阪' })
    diff.load_index(first .. '\none\n', { first, 'one' })
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'one', 'two' })
    diff.normal('Go漢字')
    assert.equals(cp932('東京\none\n漢字\n'), diff.stage())
  end)

  it('duplicates a Git line after the working file loses its copy', function()
    local first = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'end' })
    diff.load_index(first .. '\nend\n', { first, 'end' })
    api.nvim_buf_set_lines(diff.working, 0, 1, false, {})
    diff.normal('1Gyyp')
    assert.equals(cp932('日本\n日本\nend\n'), diff.stage())
  end)

  it('remembers a UTF-8 hunk when its pane becomes ASCII and is shown again', function()
    local first = cp932('東京')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '東京', '大阪', 'work' })
    diff.load_index(first .. '\nrest\n', { first, 'rest' }, { first, cp932('京都'), 'head' })
    diff.show_comparison()
    diff.edit(1, 1, { '大阪' })
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work' })
    diff.show_comparison(diff.base)
    diff.edit(2, 2, { '京都' })
    diff.show_comparison()
    refuses('source changed')
  end)

  it('keeps a complete replacement undone before a switch and redone after it', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'new', '東京' })
    local original = { cp932('日本'), 'old', cp932('東京') }
    diff.load_index(table.concat(original, '\n') .. '\n', original)
    diff.edit(0, -1, { '日本', 'new', '東京' })
    diff.navigate('undo')
    diff.prepare_index({ original[1], 'base', original[3] })
    diff.navigate('redo')
    assert.equals('日本\nnew\n東京\n', diff.stage())
  end)

  for _, encoding in ipairs({ 'utf-8', 'cp932' }) do
    local bytes = encoding == 'cp932' and cp932 or identity
    local other = encoding == 'cp932' and identity or cp932
    local opposite = encoding == 'cp932' and 'utf-8' or 'cp932'

    it('duplicates a ' .. encoding .. ' line from Git with one comparison open', function()
      vim.bo[diff.working].fileencoding = opposite
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
      diff.load_index(bytes('日本\nold\n'), { bytes('日本'), 'old' })
      diff.normal('1Gyyp')
      assert.equals(bytes('日本\n日本\nold\n'), diff.stage())
    end)

    it('keeps ' .. encoding .. ' when one index line moves past another', function()
      vim.bo[diff.working].fileencoding = opposite
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加' })
      local first, second = bytes('日本'), bytes('京都')
      diff.load_index(first .. '\n' .. second .. '\n', { first, second })
      diff.normal('1Gddp')
      assert.equals(second .. '\n' .. first .. '\n', diff.stage())
    end)

    it('stages typed ' .. encoding .. ' text twice without a working file', function()
      local original = bytes('日本')
      diff.load_index(original .. '\nold\n', { original, 'old' })
      api.nvim_buf_delete(diff.working, { unload = true })
      diff.show_comparison()
      diff.edit(1, 2, { '東京' })
      assert.equals(bytes('日本\n東京\n'), diff.stage())
      diff.edit(2, 2, { '大阪' })
      assert.equals(bytes('日本\n東京\n大阪\n'), diff.stage())
    end)

    it('adds typed ' .. encoding .. ' text to a commit hunk without a working file', function()
      local first = bytes('日本')
      diff.load_index(first .. '\nold\n', { first, 'old' }, { first, bytes('京都') })
      api.nvim_buf_delete(diff.working, { unload = true })
      diff.edit(1, 2, { '京都' })
      diff.show_comparison()
      diff.edit(2, 2, { '東京' })
      assert.equals(bytes('日本\n京都\n東京\n'), diff.stage())
    end)

    -- A write can remove a Japanese line from Git before undo restores it.
    local function delete_and_undo(index, commit)
      vim.bo[diff.working].fileencoding = encoding
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '大阪', 'end' })
      index = vim.tbl_map(bytes, index)
      diff.load_index(table.concat(index, '\n') .. '\n', index, { other(commit), 'head' })
      diff.edit(0, 1, {})
      diff.stage()
      diff.show_comparison()
      diff.navigate('undo')
    end

    for _, commit in ipairs({ '東京', '日本' }) do
      it(
        'restores a staged ' .. encoding .. ' deletion beside a ' .. commit .. ' commit',
        function()
          delete_and_undo({ '日本', 'end' }, commit)
          diff.edit(1, 2, { 'edited' })
          assert.equals(bytes('日本\nedited\n'), diff.stage())
        end
      )
    end

    it('keeps the ' .. encoding .. ' pane visible at undo across a later switch', function()
      delete_and_undo({ '日本', 'end' }, '東京')
      diff.show_comparison(diff.base)
      diff.edit(1, 2, { 'edited' })
      assert.equals(bytes('日本\nedited\n'), diff.stage())
    end)

    it('keeps a restored ' .. encoding .. ' line through another undo in the other pane', function()
      vim.bo[diff.working].fileencoding = encoding
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '大阪', 'end' })
      diff.load_index(
        bytes('日本\nx\ny\n'),
        { bytes('日本'), 'x', 'y' },
        { other('東京'), 'head' }
      )
      diff.show_comparison()
      diff.edit(1, 2, { 'a' })
      diff.edit(0, 1, {})
      assert.equals('a\ny\n', diff.stage())
      diff.navigate('undo')
      diff.show_comparison(diff.base)
      diff.navigate('undo')
      diff.edit(2, 3, { 'c' })
      assert.equals(bytes('日本\nx\nc\n'), diff.stage())
    end)

    it('adds a ' .. encoding .. ' hunk after restoring a staged deletion', function()
      delete_and_undo({ '日本', 'end' }, '東京')
      diff.edit(1, 1, { '大阪' })
      assert.equals(bytes('日本\n大阪\nend\n'), diff.stage())
    end)

    it('restores one of two ' .. encoding .. ' lines after a staged deletion', function()
      delete_and_undo({ '日本', '京都', 'end' }, '東京')
      diff.edit(2, 3, { 'edited' })
      assert.equals(bytes('日本\n京都\nedited\n'), diff.stage())
    end)
  end

  it('refuses a line restored from before the index changed its encoding', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '大阪', 'end' })
    diff.load_index('first\nend\n', { 'first', 'end' }, { '東京', 'head' })
    diff.edit(1, 2, { 'last' })
    diff.show_comparison()
    diff.edit(0, 1, { '大阪' })
    assert.equals(cp932('大阪') .. '\nlast\n', diff.stage())
    diff.show_comparison(diff.base)
    diff.edit(0, -1, { '東京', 'head' })
    assert.equals('東京\nhead\n', diff.stage())
    diff.navigate('undo')
    diff.show_comparison()
    diff.edit(1, 2, { 'edited' })
    refuses('cannot convert a partial change')
  end)

  -- With 'undolevels' at 0, a second u redoes the change.
  it('keeps the source of a hunk undone after a toggle and a write', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index('old\nend\n', { 'old', 'end' }, { cp932('別'), 'head' })
    vim.bo[diff.index].undolevels = 0
    diff.edit(1, 2, { 'edited' })
    diff.show_comparison()
    diff.edit(0, 1, { '追加' })
    diff.edit(0, 1, { 'old' })
    diff.navigate('undo')
    diff.navigate('undo')
    assert.equals('old\nedited\n', diff.stage())
    diff.navigate('undo')
    assert.equals('追加\nedited\n', diff.stage())
  end)

  it('keeps the commit hunk encoding after a complete match is toggled', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', '追加', 'old' })
    diff.load_index('old\n', { 'old' }, { japanese, 'head' })
    vim.bo[diff.index].undolevels = 0
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.edit(1, 1, { '追加' })
    diff.navigate('undo')
    diff.navigate('undo')
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    assert.equals(japanese .. '\nold\n', diff.stage())
  end)

  it('restores the original encoding of a deletion toggled before the write', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index(japanese .. '\nold\n', { japanese, 'old' })
    vim.bo[diff.index].undolevels = 0
    diff.edit(0, 1, {})
    diff.navigate('undo')
    diff.navigate('undo')
    assert.equals('old\n', diff.stage())
    diff.navigate('undo')
    assert.equals(japanese .. '\nold\n', diff.stage())
  end)
end)
