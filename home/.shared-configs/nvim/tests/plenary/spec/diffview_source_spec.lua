local api = vim.api
local fixture = require('diffview_fixture')

describe('Diffview line sources', function()
  local diff

  before_each(function()
    diff = fixture.new()
  end)

  after_each(function()
    diff.close()
  end)

  local function encodings()
    return {
      ['utf-8'] = function(text)
        return text
      end,
      cp932 = function(text)
        return assert(vim.iconv(text, 'utf-8', 'cp932'))
      end,
    }
  end

  local function copy_shared_line(levels)
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'gap', 'working' })
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    diff.load_index('old\ngap\nrest\n', { 'old', 'gap', 'rest' }, { cp932, 'gap', 'commit' })
    vim.bo[diff.index].undolevels = levels
    api.nvim_buf_set_lines(diff.index, 0, 1, false, api.nvim_buf_get_lines(diff.base, 0, 1, false))
    diff.show_comparison()
    return cp932
  end

  it('uses the new source after discarding and recopying identical text with undo off', function()
    copy_shared_line(-1)
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { 'old' })
    api.nvim_buf_set_lines(
      diff.index,
      0,
      1,
      false,
      api.nvim_buf_get_lines(diff.working, 0, 1, false)
    )
    assert.equals('日本\ngap\nrest\n', diff.stage())
  end)

  it('recognizes a fresh copy even when the undo number and final text are unchanged', function()
    copy_shared_line(1000)
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    api.nvim_buf_set_lines(
      diff.index,
      0,
      0,
      false,
      api.nvim_buf_get_lines(diff.working, 0, 1, false)
    )
    diff.show_comparison(diff.base)
    assert.equals('日本\ngap\nrest\n', diff.stage())
  end)

  it('uses the working copy when the commit occurrence is removed after a refused write', function()
    copy_shared_line(-1)
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '日本' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('cannot combine', err)
    assert.equals('old\ngap\nrest\n', diff.git('show', ':' .. diff.path))
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals('日本\ngap\nrest\n', diff.stage())
  end)

  it('keeps the commit occurrence when a duplicate inserted above it is removed', function()
    local cp932 = copy_shared_line(-1)
    api.nvim_buf_set_lines(
      diff.index,
      0,
      0,
      false,
      api.nvim_buf_get_lines(diff.working, 0, 1, false)
    )
    diff.show_comparison(diff.base)
    diff.show_comparison()
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals(cp932 .. '\ngap\nrest\n', diff.stage())
  end)

  it('retains the source of a moved line absent from the working file', function()
    local cp932 = diff.copy_commit_hunk(-1)
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '日本' })
    assert.equals('rest\n' .. cp932 .. '\n', diff.stage())
  end)

  it('follows a shifted line when undo stops between two comparison switches', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'working' })
    diff.load_index('one\nold\n', { 'one', 'old' }, { 'one', cp932 })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { '日本' })
    diff.show_comparison()
    -- The next switch sees both edits. Undo removes just the second one.
    vim.bo[diff.index].undolevels = 1
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    vim.bo[diff.index].undolevels = 1
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { 'new' })
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    diff.show_comparison()
    assert.equals(cp932 .. '\n', diff.stage())
  end)

  -- Setting 'undolevels' starts a separate undo block for each edit.
  local function edit_range(first, last, text)
    vim.bo[diff.index].undolevels = 1
    api.nvim_buf_set_lines(diff.index, first, last, false, { text })
  end

  it('restores a removed line at its shifted position on a short undo history', function()
    local cp932 = copy_shared_line(1)
    edit_range(0, 0, 'top')
    edit_range(1, 2, 'old')
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    diff.show_comparison()
    assert.equals('top\n' .. cp932 .. '\ngap\nrest\n', diff.stage())
  end)

  it('keeps the new copy when undo reveals text identical to the discarded copy', function()
    copy_shared_line(1)
    edit_range(0, 1, 'old')
    edit_range(0, 1, '日本')
    edit_range(0, 1, '東京')
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    diff.show_comparison()
    assert.equals('日本\ngap\nrest\n', diff.stage())
  end)

  it('restores the earlier encoding when a complete conversion is undone before a move', function()
    local cp932 = copy_shared_line(1)
    api.nvim_buf_set_lines(diff.working, 2, 3, false, { '追加' })
    edit_range(2, 3, '追加')
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    edit_range(0, 0, 'top')
    assert.equals('top\n' .. cp932 .. '\ngap\nrest\n', diff.stage())
  end)

  local function edit_block(first, last, lines)
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_set_lines(diff.index, first, last, false, lines)
  end

  it('restores a commit hunk copied before the oldest undo entry', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', '東京', 'working' })
    diff.load_index('a\nb\nc\n', { 'a', 'b', 'c' }, { cp932, 'b', 'commit' })
    vim.bo[diff.index].undolevels = 2
    -- Neovim drops the first entry. The comparison never shows its result.
    for _, text in ipairs({ '日本', 'one', 'two' }) do
      edit_block(0, 1, { text })
    end
    diff.show_comparison()
    diff.navigate('undo')
    diff.navigate('undo')
    edit_block(1, 2, { '東京' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('cannot combine', err)
    diff.navigate('undo')
    edit_block(2, 3, { 'edited' })
    assert.equals(cp932 .. '\nb\nedited\n', diff.stage())
  end)

  it('restores a commit hunk when its removal is redone and undone after a switch', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'edited', '日本', '追加' })
    diff.load_index('rest\n', { 'rest' }, { cp932, 'rest' })
    edit_block(0, 0, { '日本' })
    edit_block(0, 1, {})
    diff.navigate('undo')
    diff.show_comparison()
    diff.navigate('redo')
    diff.navigate('undo')
    edit_block(1, 2, { 'edited' })
    assert.equals(cp932 .. '\nedited\n', diff.stage())
  end)

  it('follows each toggle when undolevels is zero', function()
    copy_shared_line(0)
    edit_block(0, 1, {})
    edit_block(0, 0, { '日本' })
    edit_block(0, 0, { 'top' })
    for _ = 1, 3 do
      diff.navigate('undo')
    end
    assert.same({ '日本', 'gap', 'rest' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    assert.equals('日本\ngap\nrest\n', diff.stage())
  end)

  it('keeps the commit hunk encoding after a corrected typing slip or :move', function()
    local cp932 = copy_shared_line(1000)
    api.nvim_buf_call(diff.index, function()
      api.nvim_feedkeys(vim.keycode('1GA語<BS><Esc>'), 'xt', false)
      vim.cmd('silent 1move 2')
    end)
    assert.equals('gap\n' .. cp932 .. '\nrest\n', diff.stage())
  end)

  local function normal(command)
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent normal! ' .. vim.keycode(command))
    end)
  end

  -- These commands report the lines before their bytes, or replace a range
  -- without changing its text. None of them copies from the other pane.
  local same_line = {
    ['swapping two characters twice'] = function()
      normal('1G0xp')
      normal('1G0xp')
    end,
    ['a one-word paste elsewhere and :move'] = function()
      vim.fn.setreg('q', 'q', 'c')
      normal('3G$"qp')
      diff.navigate('1move 2')
    end,
    ['deleting across two lines and a corrected slip'] = function()
      normal('2Glvjd')
      normal('1GAz')
      normal('1G$x')
    end,
    ['an identity filter'] = function()
      diff.navigate('%!git stripspace')
    end,
  }
  for name, edit in pairs(same_line) do
    it('keeps the commit hunk encoding after ' .. name, function()
      copy_shared_line(1000)
      edit()
      local text = table.concat(api.nvim_buf_get_lines(diff.index, 0, -1, false), '\n') .. '\n'
      assert.matches('日本\n', text)
      assert.equals(vim.iconv(text, 'utf-8', 'cp932'), diff.stage())
    end)
  end

  it('keeps the source of a cut line when the working file changes before the paste', function()
    local cp932 = diff.copy_commit_hunk(1000)
    api.nvim_buf_set_lines(diff.working, 1, 2, false, { 'edited' })
    normal('1Gddp')
    assert.equals('rest\n' .. cp932 .. '\n', diff.stage())
  end)

  -- A copy of a line that Git has follows the index, whichever pane is open.
  for _, encoding in ipairs({ 'utf-8', 'cp932' }) do
    for _, view in ipairs({ 'staged', 'working' }) do
      it(('duplicates a %s line from Git in the %s comparison'):format(encoding, view), function()
        local function index(text)
          return encoding == 'cp932' and vim.iconv(text, 'utf-8', 'cp932') or text
        end
        vim.bo[diff.working].fileencoding = encoding == 'cp932' and 'utf-8' or 'cp932'
        api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
        diff.load_index(
          index('日本\nold\n'),
          { index('日本'), 'old' },
          { index('別'), 'head' }
        )
        if view == 'staged' then
          diff.show_comparison()
        end
        edit_block(1, 2, { 'edit' })
        diff.show_comparison(view == 'staged' and diff.base or nil)
        normal('1Gyyp')
        assert.equals(index('日本\n日本\nedit\n'), diff.stage())
      end)
    end
  end

  -- Both comparisons agree on the encoding. Only one matches the whole pane.
  for _, older in ipairs({ 'commit', 'working' }) do
    it('refuses a partial conversion that matches only the older ' .. older .. ' pane', function()
      local header = vim.iconv('見出し', 'utf-8', 'cp932')
      local original = header .. '\none\ntwo\n'
      local complete = { '見出し', '日本', '東京' }
      local longer = { '見出し', '日本', '東京', 'footer' }
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, older == 'commit' and longer or complete)
      diff.load_index(original, { header, 'one', 'two' }, older == 'commit' and complete or longer)
      if older == 'working' then
        diff.show_comparison()
      end
      edit_block(1, 2, { '日本' })
      diff.show_comparison(older == 'working' and diff.base or nil)
      edit_block(2, 3, { '東京' })
      local ok, err = pcall(diff.stage)
      assert.is_false(ok)
      assert.matches('partial change', err)
      assert.equals(original, diff.git('show', ':' .. diff.path))
    end)
  end

  it(
    'refuses a commit copy redone after a switch and duplicated beside the line from Git',
    function()
      local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'working' })
      diff.load_index('日本\nrest\n', { '日本', 'rest' }, { cp932, 'head' })
      edit_block(0, 0, { '日本' })
      diff.navigate('undo')
      diff.show_comparison()
      diff.navigate('redo')
      normal('1Gyyp')
      normal('3Gdd')
      local ok, err = pcall(diff.stage)
      assert.is_false(ok)
      assert.matches('partial change', err)
    end
  )

  it('refuses two commit copies after the matching line from Git is removed', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'working' })
    diff.load_index('日本\nrest\n', { '日本', 'rest' }, { cp932, 'head' })
    edit_block(0, 0, { '日本' })
    diff.show_comparison()
    normal('1Gyyp')
    normal('3Gdd')
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('partial change', err)
    assert.equals('日本\nrest\n', diff.git('show', ':' .. diff.path))
  end)

  for _, encoding in ipairs({ 'utf-8', 'cp932' }) do
    it('duplicates a ' .. encoding .. ' line from Git with one comparison open', function()
      local function index(text)
        return encoding == 'cp932' and vim.iconv(text, 'utf-8', 'cp932') or text
      end
      vim.bo[diff.working].fileencoding = encoding == 'cp932' and 'utf-8' or 'cp932'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
      diff.load_index(index('日本\nold\n'), { index('日本'), 'old' })
      normal('1Gyyp')
      assert.equals(index('日本\n日本\nold\n'), diff.stage())
    end)
  end

  it('refuses a duplicate when the working file supplies it in another encoding', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'old', '日本', 'footer' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    edit_block(2, 2, { '日本' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('partial change', err)
    assert.equals(cp932 .. '\nold\n', diff.git('show', ':' .. diff.path))
  end)

  it('duplicates a line from Git restored by undo after a comparison switch', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    normal('1Gdd')
    diff.prepare_index({ '別', 'head' })
    diff.navigate('undo')
    normal('1Gyyp')
    assert.equals(cp932 .. '\n' .. cp932 .. '\nold\n', diff.stage())
  end)

  it('duplicates the nearest of two copies from different panes', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'new' })
    diff.load_index(
      'one\ntwo\n',
      { 'one', 'two' },
      { vim.iconv('日本', 'utf-8', 'cp932'), 'head' }
    )
    edit_block(0, 1, { '日本' })
    diff.show_comparison()
    edit_block(1, 2, { '日本' })
    diff.show_comparison(diff.base)
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { 'edited' })
    diff.show_comparison()
    normal('2Gyyp')
    normal('1Gdd')
    assert.equals('日本\n日本\n', diff.stage())
  end)

  it('duplicates a line from Git after a write and a comparison switch', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    edit_block(1, 2, { 'edit' })
    assert.equals(cp932 .. '\nedit\n', diff.stage())
    diff.prepare_index({ vim.iconv('別', 'utf-8', 'cp932'), 'head' })
    normal('1Gyyp')
    assert.equals(cp932 .. '\n' .. cp932 .. '\nedit\n', diff.stage())
  end)

  it('restores the encoding of a duplicate after its written deletion is undone', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index(
      cp932 .. '\nold\n',
      { cp932, 'old' },
      { vim.iconv('別', 'utf-8', 'cp932'), 'head' }
    )
    diff.show_comparison()
    edit_block(1, 2, { 'edit' })
    diff.show_comparison(diff.base)
    normal('1Gyyp')
    normal('1Gdd')
    normal('1Gdd')
    assert.equals('edit\n', diff.stage())
    diff.navigate('undo')
    edit_block(1, 2, { 'again' })
    assert.equals(cp932 .. '\nagain\n', diff.stage())
  end)

  it('keeps the commit hunk encoding when :sort! swaps equal lines', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'working' })
    diff.load_index('old\nrest\nrest\n', { 'old', 'rest', 'rest' }, { cp932, 'rest' })
    edit_block(0, 1, { '日本' })
    diff.show_comparison()
    diff.navigate('sort!')
    assert.equals(cp932 .. '\nrest\nrest\n', diff.stage())
  end)

  it('keeps the commit hunk encoding after sorting and then duplicating the line', function()
    local cp932 = copy_shared_line(1000)
    diff.navigate('sort')
    -- The working file loses its own copy while the commit is on screen.
    diff.show_comparison(diff.base)
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { 'edited' })
    diff.show_comparison()
    normal('3Gyyp')
    assert.equals('gap\nrest\n' .. cp932 .. '\n' .. cp932 .. '\n', diff.stage())
  end)

  it('uses the working encoding when only the copy taken from that pane is kept', function()
    diff.copy_commit_hunk(1000)
    -- The working file gains the same line while it is on screen.
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { '日本' })
    edit_block(1, 1, { '日本' })
    normal('1Gdd')
    assert.equals('日本\nrest\n', diff.stage())
  end)

  it('keeps a complete conversion that is undone and redone in the other comparison', function()
    copy_shared_line(1000)
    api.nvim_buf_set_lines(diff.working, 2, 3, false, { '追加' })
    edit_block(2, 3, { '追加' })
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    diff.navigate('redo')
    assert.equals('日本\ngap\n追加\n', diff.stage())
  end)

  it('keeps a complete replacement undone before a switch and redone after it', function()
    local function cp932(text)
      return vim.iconv(text, 'utf-8', 'cp932')
    end
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'new', '東京' })
    local original = { cp932('日本'), 'old', cp932('東京') }
    diff.load_index(table.concat(original, '\n') .. '\n', original)
    edit_block(0, -1, { '日本', 'new', '東京' })
    diff.navigate('undo')
    diff.prepare_index({ original[1], 'base', original[3] })
    diff.navigate('redo')
    assert.equals('日本\nnew\n東京\n', diff.stage())
  end)

  it('keeps a complete conversion after a later edit is redone and undone again', function()
    copy_shared_line(1000)
    api.nvim_buf_set_lines(diff.working, 2, 3, false, { '追加' })
    edit_block(2, 3, { '追加' })
    edit_block(2, 3, { '東京' })
    diff.navigate('undo')
    diff.show_comparison(diff.base)
    diff.navigate('redo')
    diff.navigate('undo')
    assert.equals('日本\ngap\n追加\n', diff.stage())
  end)

  it('recognizes a complete conversion at the oldest remaining undo position', function()
    copy_shared_line(0)
    api.nvim_buf_set_lines(diff.working, 2, 3, false, { '追加' })
    edit_block(2, 3, { '追加' })
    edit_block(2, 3, { '東京' })
    diff.navigate('undo')
    diff.show_comparison(diff.base)
    assert.equals('日本\ngap\n追加\n', diff.stage())
  end)

  it('does not carry a full match into a redone ASCII edit', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' }, { cp932, 'base' })
    edit_block(1, 2, { 'staged' })
    diff.show_comparison()
    edit_block(0, -1, { 'new', 'あ' })
    edit_block(0, 1, { 'edited' })
    diff.navigate('undo')
    assert.equals('new\nあ\n', diff.stage())
    diff.navigate('redo')
    assert.equals('edited\nあ\n', diff.stage())
  end)

  it('follows an index pane that was emptied and filled again', function()
    copy_shared_line(1000)
    vim.v.errmsg = ''
    normal('ggdG')
    normal('i東京')
    assert.equals('', vim.v.errmsg)
    normal('A語')
    normal('$x')
    assert.equals('東京\n', diff.stage())
  end)

  it('explains how to recover an index pane that was reloaded', function()
    copy_shared_line(1000)
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent edit!')
    end)
    api.nvim_buf_set_lines(diff.index, 0, -1, false, { 'typed' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('bwipeout', err)
    assert.equals('old\ngap\nrest\n', diff.git('show', ':' .. diff.path))
  end)

  it('keeps the source of a slip typed in both comparisons and corrected later', function()
    local cp932 = copy_shared_line(1000)
    normal('1GA語')
    diff.show_comparison(diff.base)
    normal('1GA語')
    normal('1G$xx')
    assert.equals(cp932 .. '\ngap\nrest\n', diff.stage())
  end)

  it('uses the working encoding for a line that left the working file before the paste', function()
    copy_shared_line(1000)
    edit_block(0, 1, { 'old' })
    api.nvim_buf_set_lines(diff.working, 0, 1, false, {})
    edit_block(0, 1, { '日本' })
    assert.equals('日本\ngap\nrest\n', diff.stage())
  end)

  it('keeps a complete transfer after two switches and an ASCII edit', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    edit_block(0, -1, { 'new', 'あ' })
    diff.prepare_index({ cp932, 'base' })
    diff.show_comparison()
    edit_block(0, 1, { 'edited' })
    assert.equals('edited\n' .. cp932 .. '\n', diff.stage())
  end)

  it('keeps the source of a hunk on another undo branch when you switch comparisons', function()
    diff.copy_commit_hunk(1000)
    edit_block(1, 2, { 'edited' })
    edit_block(0, 1, { '追加' })
    local copied = vim.fn.undotree(diff.index).seq_cur
    diff.navigate('undo')
    edit_block(1, 2, { 'other' })
    diff.show_comparison(diff.base)
    diff.show_comparison()
    diff.navigate('undo ' .. copied)
    assert.equals('追加\nedited\n', diff.stage())
  end)

  it('takes the working encoding when :diffget moves a commit line', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'one', 'two' })
    diff.load_index('one\ntwo\n', { 'one', 'two' }, { 'one', 'two', cp932 })
    edit_block(2, 2, { '日本' })
    diff.show_comparison()
    vim.cmd('tabnew')
    api.nvim_win_set_buf(0, diff.working)
    vim.cmd('diffthis | vsplit')
    api.nvim_win_set_buf(0, diff.index)
    vim.cmd('diffthis | 0,$diffget | diffoff! | tabclose')
    assert.same({ '日本', 'one', 'two' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    assert.equals('日本\none\ntwo\n', diff.stage())
  end)

  it('stages typed text twice while no working file is open', function()
    for encoding, bytes in pairs(encodings()) do
      diff.close()
      diff = fixture.new()
      local original = bytes('日本')
      diff.load_index(original .. '\nold\n', { original, 'old' })
      api.nvim_buf_delete(diff.working, { unload = true })
      diff.show_comparison()
      edit_block(1, 2, { '東京' })
      assert.equals(bytes('日本\n東京\n'), diff.stage(), encoding)
      edit_block(2, 2, { '大阪' })
      assert.equals(bytes('日本\n東京\n大阪\n'), diff.stage(), encoding)
    end
  end)

  it('duplicates a line that was staged before its commit pane closed', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work' })
    diff.load_index('old\nrest\n', { 'old', 'rest' }, { cp932, 'rest' })
    edit_block(0, 1, { '日本' })
    diff.show_comparison()
    assert.equals(cp932 .. '\nrest\n', diff.stage())
    api.nvim_buf_delete(diff.base, { unload = true })
    diff.show_comparison()
    normal('1Gyyp')
    assert.equals(cp932 .. '\n' .. cp932 .. '\nrest\n', diff.stage())
  end)

  it('keeps the index encoding when one of its lines moves past another', function()
    for encoding, bytes in pairs(encodings()) do
      diff.close()
      diff = fixture.new()
      vim.bo[diff.working].fileencoding = encoding == 'cp932' and 'utf-8' or 'cp932'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加' })
      local first, second = bytes('日本'), bytes('京都')
      diff.load_index(first .. '\n' .. second .. '\n', { first, second })
      normal('1Gddp')
      assert.equals(second .. '\n' .. first .. '\n', diff.stage(), encoding)
    end
  end)

  it('refuses one paste that takes lines from both comparisons', function()
    -- Table order differs between texts, so try several.
    local texts = { '日本', '東京', '大阪' }
    for _, working in ipairs(texts) do
      for _, commit in ipairs(texts) do
        if working ~= commit then
          diff.close()
          diff = fixture.new()
          local title = vim.iconv('見出し', 'utf-8', 'cp932')
          local original = title .. '\none\ntwo\n'
          vim.bo[diff.working].fileencoding = 'utf-8'
          api.nvim_buf_set_lines(diff.working, 0, -1, false, { '見出し', working, 'end' })
          diff.load_index(original, { title, 'one', 'two' }, { '見出し', working, commit })
          edit_block(2, 3, { commit })
          diff.show_comparison()
          edit_block(1, 2, { working })
          normal('2GVjd')
          normal('p')
          local ok, err = pcall(diff.stage)
          assert.is_false(ok, working .. commit)
          assert.matches('cannot convert a partial change', err)
          assert.equals(original, diff.git('show', ':' .. diff.path))
        end
      end
    end
  end)

  -- A write can remove a Japanese line from Git before undo restores it.
  for encoding, bytes in pairs(encodings()) do
    local other = encodings()[encoding == 'cp932' and 'utf-8' or 'cp932']

    local function delete_and_undo(index, commit)
      vim.bo[diff.working].fileencoding = encoding
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '大阪', 'end' })
      index = vim.tbl_map(bytes, index)
      diff.load_index(table.concat(index, '\n') .. '\n', index, { other(commit), 'head' })
      edit_block(0, 1, {})
      diff.stage()
      diff.show_comparison()
      diff.navigate('undo')
    end

    it('restores a staged deletion in ' .. encoding .. ' after a comparison switch', function()
      for _, commit in ipairs({ '東京', '日本' }) do
        diff.close()
        diff = fixture.new()
        delete_and_undo({ '日本', 'end' }, commit)
        edit_block(1, 2, { 'edited' })
        assert.equals(bytes('日本\nedited\n'), diff.stage(), commit)
      end
    end)

    it('adds a ' .. encoding .. ' hunk after restoring a staged deletion', function()
      delete_and_undo({ '日本', 'end' }, '東京')
      edit_block(1, 1, { '大阪' })
      assert.equals(bytes('日本\n大阪\nend\n'), diff.stage())
    end)

    it('restores one of two ' .. encoding .. ' lines after a staged deletion', function()
      delete_and_undo({ '日本', '京都', 'end' }, '東京')
      edit_block(2, 3, { 'edited' })
      assert.equals(bytes('日本\n京都\nedited\n'), diff.stage())
    end)
  end

  it('refuses a line restored from before the index changed its encoding', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '大阪', 'end' })
    diff.load_index('first\nend\n', { 'first', 'end' }, { '東京', 'head' })
    edit_block(1, 2, { 'last' })
    diff.show_comparison()
    edit_block(0, 1, { '大阪' })
    assert.equals(vim.iconv('大阪', 'utf-8', 'cp932') .. '\nlast\n', diff.stage())
    diff.show_comparison(diff.base)
    edit_block(0, -1, { '東京', 'head' })
    assert.equals('東京\nhead\n', diff.stage())
    diff.navigate('undo')
    diff.show_comparison()
    edit_block(1, 2, { 'edited' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('cannot convert a partial change', err)
    assert.equals('東京\nhead\n', diff.git('show', ':' .. diff.path))
  end)

  -- With 'undolevels' at 0, a second u redoes the change.
  it('keeps the source of a hunk undone after a toggle and a write', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index('old\nend\n', { 'old', 'end' }, { vim.iconv('別', 'utf-8', 'cp932'), 'head' })
    vim.bo[diff.index].undolevels = 0
    edit_block(1, 2, { 'edited' })
    diff.show_comparison()
    edit_block(0, 1, { '追加' })
    edit_block(0, 1, { 'old' })
    diff.navigate('undo')
    diff.navigate('undo')
    assert.equals('old\nedited\n', diff.stage())
    diff.navigate('undo')
    assert.equals('追加\nedited\n', diff.stage())
  end)

  it('keeps the commit hunk encoding after a complete match is toggled', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', '追加', 'old' })
    diff.load_index('old\n', { 'old' }, { cp932, 'head' })
    vim.bo[diff.index].undolevels = 0
    edit_block(0, 0, { '日本' })
    diff.show_comparison()
    edit_block(1, 1, { '追加' })
    diff.navigate('undo')
    diff.navigate('undo')
    diff.show_comparison(diff.base)
    diff.navigate('undo')
    assert.equals(cp932 .. '\nold\n', diff.stage())
  end)

  it('restores the original encoding of a deletion toggled before the write', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'new' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    vim.bo[diff.index].undolevels = 0
    edit_block(0, 1, {})
    diff.navigate('undo')
    diff.navigate('undo')
    assert.equals('old\n', diff.stage())
    diff.navigate('undo')
    assert.equals(cp932 .. '\nold\n', diff.stage())
  end)
end)
