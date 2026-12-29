local api = vim.api
local fixture = require('diffview_fixture')

describe('Diffview copies and sorts', function()
  local diff

  before_each(function()
    diff = fixture.new()
  end)

  after_each(function()
    diff.close()
  end)

  local cp932 = fixture.cp932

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
      diff.refuses('partial change')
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
    diff.refuses('partial change')
  end)

  it('refuses a duplicate when the working file supplies it in another encoding', function()
    local japanese = cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'old', '日本', 'footer' })
    diff.load_index(japanese .. '\nold\n', { japanese, 'old' })
    diff.edit(2, 2, { '日本' })
    diff.refuses('partial change')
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
    diff.refuses('partial change')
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
    diff.refuses('partial change')
  end)

  local function paste_between_copies(row)
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'a', 'b' })
    diff.load_index('a\nb\n日本\n', { 'a', 'b', '日本' }, { cp932('日本'), 'head' })
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.edit(row, row, { '日本', '日本' })
    diff.normal('1Gdd')
  end

  it('takes the left copy for a whole paste equidistant from two sources', function()
    paste_between_copies(2)
    diff.refuses('partial change')
  end)

  it('takes the closer right copy without counting the pasted lines themselves', function()
    paste_between_copies(3)
    assert.equals('a\nb\n日本\n日本\n日本\n', diff.stage())
  end)

  local function two_panes(commit_line, working_encoding)
    vim.bo[diff.working].fileencoding = working_encoding or 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '2 日本', 'working' })
    diff.load_index('10 end\n', { '10 end' }, { commit_line, 'head' })
    diff.edit(1, 1, { '2 日本' })
    diff.show_comparison()
    diff.edit(0, 0, { '2 日本' })
  end

  -- :sort n and :sort! report the same final text with opposite copy order.
  -- In all four cases the second line is one of the two identical copies.
  for _, command in ipairs({ 'sort n', 'sort!', 'sort! n', 'sort' }) do
    it('refuses to guess which copy survived :' .. command, function()
      two_panes(cp932('2 日本'))
      diff.normal(':' .. command .. '<CR>')
      diff.normal('2Gdd')
      diff.refuses('identical lines')
    end)
  end

  it('stages the working copy if the commit copy is removed before sorting', function()
    two_panes(cp932('2 日本'))
    diff.normal(':sort n<CR>')
    diff.normal('2Gdd')
    diff.refuses('identical lines')
    diff.navigate('undo')
    diff.navigate('undo')
    diff.normal('3Gdd')
    diff.normal(':sort n<CR>')
    assert.equals('2 日本\n10 end\n', diff.stage())
  end)

  it('can discard both copies and start over without undo', function()
    two_panes(cp932('2 日本'))
    vim.bo[diff.index].undolevels = -1
    diff.navigate('sort n')
    diff.normal('2Gdd')
    diff.refuses('identical lines')
    diff.normal('1Gdd')
    diff.edit(0, 0, { '2 日本' })
    assert.equals('2 日本\n10 end\n', diff.stage())
  end)

  it('retains the ambiguity after undo and redo of a numeric sort', function()
    two_panes(cp932('2 日本'))
    diff.normal(':sort n<CR>')
    diff.navigate('undo')
    diff.navigate('redo')
    diff.normal('1Gdd')
    diff.refuses('identical lines')
  end)

  it('refuses a scripted numeric sort with both copies below the header', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '2日本', 'working' })
    diff.load_index('10header\n', { '10header' }, { cp932('2日本'), 'head' })
    diff.edit(1, 1, { '2日本' })
    diff.show_comparison()
    diff.edit(2, 2, { '2日本' })
    diff.navigate('sort n')
    diff.normal('2Gdd')
    diff.refuses('identical lines')
  end)

  it('allows either order when both copies are UTF-8', function()
    two_panes('2 日本')
    diff.navigate('sort n')
    diff.normal('2Gdd')
    assert.equals('2 日本\n10 end\n', diff.stage())
  end)

  it('ignores a differently encoded pane that supplied neither copy', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '2 日本', 'working' })
    diff.load_index('10 end\n2 日本\n', { '10 end', '2 日本' }, { cp932('追加'), 'head' })
    diff.edit(0, 1, { '10 final' })
    diff.show_comparison()
    diff.edit(0, 0, { '2 日本' })
    diff.normal(':sort n<CR>')
    assert.equals('2 日本\n2 日本\n10 final\n', diff.stage())
  end)

  it('refuses when :sort u drops one of two differently encoded copies', function()
    two_panes(cp932('2 日本'))
    diff.navigate('sort u')
    diff.refuses('identical lines')
  end)

  it('uses UTF-8 for either sorted copy when Git converts the working file', function()
    two_panes('2 日本', 'cp932')
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    diff.normal(':sort u<CR>')
    diff.show_comparison(diff.base)
    assert.equals('10 end\n2 日本\n', diff.stage())
  end)

  it('rechecks the Git conversion rule after a sort and a comparison switch', function()
    two_panes('2 日本', 'cp932')
    local attributes = diff.repo .. '/.gitattributes'
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, attributes)
    diff.normal(':sort u<CR>')
    diff.show_comparison(diff.base)
    vim.fn.delete(attributes)
    diff.refuses('identical lines')
  end)

  -- Either copy can survive the sort. A conversion would also rewrite the
  -- UTF-8 header, so both CP932 panes must agree on the entire file.
  for _, match in ipairs({ 'both', 'working', 'commit' }) do
    it('checks a conversion after :sort u with a full match in ' .. match, function()
      local word, header = '2 日本', '旧'
      vim.bo[diff.working].fileencoding = 'cp932'
      local work = { word, header }
      local commit = { cp932(word), cp932(header) }
      if match ~= 'both' then
        table.insert(match == 'working' and commit or work, 'extra')
      end
      api.nvim_buf_set_lines(diff.working, 0, -1, false, work)
      diff.load_index(header .. '\n', { header }, commit)
      diff.edit(0, 0, { word })
      diff.show_comparison()
      diff.edit(2, 2, { word })
      diff.normal(':sort u<CR>')
      if match == 'both' then
        assert.equals(cp932('2 日本\n旧\n'), diff.stage())
      else
        diff.refuses('identical lines')
      end
    end)
  end

  it('protects a CP932 header when Git starts converting and only the commit matches', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'working' })
    diff.load_index(
      cp932('見出し\nend\n'),
      { cp932('見出し'), 'end' },
      { cp932('見出し'), cp932('日本'), 'end' }
    )
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.edit(1, 1, { '日本' })
    diff.normal(':sort! u<CR>')
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    diff.refuses('identical lines')
  end)

  it('keeps CP932 after sorting lines typed beside ASCII-only panes', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'work' })
    diff.load_index(cp932('見出し\nend\n'), { cp932('見出し'), 'end' }, { 'head' })
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.edit(0, 0, { '日本' })
    diff.normal(':sort u<CR>')
    assert.equals(cp932('end\n日本\n見出し\n'), diff.stage())
  end)

  local function with_header(commit_word)
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'end', '日本', '東京', '見出し' })
    diff.load_index('見出し\nend\n', { '見出し', 'end' }, { commit_word, 'head' })
  end

  for _, encoding in ipairs({ 'cp932', 'utf-8' }) do
    it('accepts a later complete working transfer over a ' .. encoding .. ' copy', function()
      with_header(encoding == 'cp932' and cp932('日本') or '日本')
      diff.edit(0, 0, { '日本' })
      diff.show_comparison()
      -- Whichever copy survives, the working pane supplied 東京 last.
      diff.edit(0, 0, { '東京', '日本' })
      diff.normal(':sort u<CR>')
      diff.show_comparison(diff.base)
      assert.equals(cp932('end\n日本\n東京\n見出し\n'), diff.stage())
    end)
  end

  it('rechecks Git rules when a newer commit copy may have survived', function()
    with_header('日本')
    local attributes = diff.repo .. '/.gitattributes'
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, attributes)
    diff.show_comparison()
    diff.edit(0, 0, { '東京', '日本' })
    diff.show_comparison(diff.base)
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.normal(':sort u<CR>')
    diff.show_comparison(diff.base)
    vim.fn.delete(attributes)
    diff.refuses('identical lines')
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, attributes)
    assert.equals('end\n日本\n東京\n見出し\n', diff.stage())
  end)

  it('keeps the index encoding when the complete working pane uses it', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'end', '日本', '見出し' })
    diff.load_index('見出し\nend\n', { '見出し', 'end' }, { cp932('日本'), 'head' })
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.edit(0, 0, { '日本' })
    diff.normal(':sort u<CR>')
    diff.show_comparison(diff.base)
    assert.equals('end\n日本\n見出し\n', diff.stage())
  end)

  it('does not convert a header when a move completes a match with the older pane', function()
    with_header(cp932('日本'))
    diff.show_comparison()
    diff.edit(0, 0, { '東京' })
    diff.show_comparison(diff.base)
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.navigate('4move 0 | 2move 2')
    assert.same(
      { 'end', '日本', '東京', '見出し' },
      api.nvim_buf_get_lines(diff.index, 0, -1, false)
    )
    diff.refuses('partial change')
  end)

  -- The commit supplies each copy of 日本 and the working pane supplies
  -- 東京. Only one pane matches the final text. The three-copy case
  -- deletes one after sorting, so the final text has at most two copies.
  local function sort_transfers(before, after, complete, visible)
    local first, second = '2 日本', '3 東京'
    local result = { first, second, '見出し' }
    if before + after > 1 then
      table.insert(result, 1, first)
    end
    vim.bo[diff.working].fileencoding = 'cp932'
    local work = complete == 'working' and result or { second, 'working' }
    local base = complete == 'commit' and result or { first, 'head' }
    api.nvim_buf_set_lines(diff.working, 0, -1, false, work)
    diff.load_index('見出し\n', { '見出し' }, vim.tbl_map(cp932, base))
    for _ = 1, before do
      diff.edit(0, 0, { first })
    end
    diff.show_comparison()
    diff.edit(0, 0, { second })
    diff.show_comparison(diff.base)
    for _ = 1, after do
      diff.edit(-1, -1, { first })
    end
    if visible == 'working' then
      diff.show_comparison()
    end
    diff.normal(':sort<CR>')
    return cp932(table.concat(result, '\n') .. '\n')
  end

  it('counts the later commit transfer when both copies survive the sort', function()
    local expected = sort_transfers(1, 1, 'commit', 'working')
    assert.equals(expected, diff.stage())
  end)

  it('allows the latest working transfer when both older commit copies survive', function()
    local expected = sort_transfers(2, 0, 'working', 'commit')
    assert.equals(expected, diff.stage())
  end)

  it('refuses a conversion when only the older working pane matches', function()
    sort_transfers(1, 1, 'working', 'working')
    diff.refuses('identical lines')
  end)

  it('keeps a later transfer when two of three commit copies survive', function()
    local expected = sort_transfers(1, 2, 'commit', 'working')
    diff.normal('1Gdd')
    assert.equals(expected, diff.stage())
  end)

  it('uses the last transfer even when distinct lines are sorted beside the other pane', function()
    sort_transfers(1, 0, 'commit', 'commit')
    diff.refuses('partial change')
  end)

  it('does not make a commit the last supplier when its older copy could have survived', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '東京', 'working' })
    diff.load_index(
      cp932('見出し\nend\n'),
      { cp932('見出し'), 'end' },
      { '見出し', '東京', '日本', 'end' }
    )
    diff.edit(2, 2, { '日本' })
    diff.show_comparison()
    diff.edit(0, 0, { '東京' })
    diff.show_comparison(diff.base)
    diff.edit(0, 0, { '日本' })
    diff.show_comparison()
    diff.normal(':sort! u<CR>')
    diff.refuses('partial change')
  end)

  local function git_copy()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '2 日本', 'working' })
    diff.load_index('10 end\n2 日本\n', { '10 end', '2 日本' }, { cp932('2 日本'), 'head' })
  end

  for _, row in ipairs({ 1, 2 }) do
    it('counts only the fresh addition after sorting and deleting row ' .. row, function()
      git_copy()
      diff.edit(0, 0, { '2 日本' })
      diff.show_comparison()
      diff.normal(':sort n<CR>')
      diff.normal(row .. 'Gdd')
      diff.edit(0, 0, { '2 日本' })
      assert.equals('2 日本\n2 日本\n10 end\n', diff.stage())
    end)
  end

  it('keeps a fresh addition when a second sort retains both copies', function()
    git_copy()
    diff.edit(0, 0, { '2 日本' })
    diff.show_comparison()
    diff.normal(':sort! n<CR>')
    diff.normal('2Gdd')
    diff.edit(0, 0, { '2 日本' })
    diff.normal(':sort! n<CR>')
    assert.equals('10 end\n2 日本\n2 日本\n', diff.stage())
  end)

  it('still checks a sorted copy that could be newer than the line outside the range', function()
    git_copy()
    diff.show_comparison()
    diff.edit(2, 2, { '2 日本' })
    diff.show_comparison(diff.base)
    diff.edit(2, 2, { '2 日本' })
    diff.normal(':1,3sort n<CR>')
    diff.normal('2Gdd')
    diff.refuses('identical lines')
  end)

  it('keeps both possible insertion times after two separate range sorts', function()
    local word = '2 日本'
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '10 end', word, 'mid', word, '1 x', word })
    diff.load_index(
      '10 end\n2 日本\nmid\n1 x\n',
      { '10 end', word, 'mid', '1 x' },
      { cp932(word), '10 end', cp932(word), 'mid', '1 x' }
    )
    diff.edit(4, 4, { 'pad' }) -- Track both panes from the first switch.
    diff.show_comparison()
    diff.edit(3, 3, { word })
    diff.show_comparison(diff.base)
    diff.edit(0, 0, { word })
    diff.show_comparison()
    diff.edit(6, 6, { word })
    diff.normal(':1,3sort n<CR>') -- Commit and Git.
    diff.normal(':5,7sort! n<CR>') -- Working copies added before and after the commit.
    diff.normal('5Gdd')
    diff.normal('1Gdd')
    diff.refuses('identical lines')
  end)

  it('refuses when :sort nu collapses separate runs of the same line', function()
    local word = '2 日本'
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { word, 'working' })
    diff.load_index('2 left\n2 right\n', { '2 left', '2 right' }, { cp932(word), 'head' })
    diff.edit(0, 0, { word, word })
    diff.edit(4, 4, { word, word })
    diff.show_comparison()
    diff.edit(3, 3, { word })
    diff.normal(':sort nu<CR>')
    -- Keep only the middle copy. Its former position cannot be inferred.
    diff.normal('4GdG')
    diff.normal('gg2dd')
    assert.same({ word }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    diff.refuses('identical lines')
  end)

  for _, case in ipairs({ { 'sort u', 'b' }, { 'sort iu', 'B' } }) do
    it('keeps the commit encoding when :' .. case[1] .. ' removes an ASCII duplicate', function()
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '2 日本', 'working' })
      diff.load_index('b\n' .. case[2] .. '\n', { 'b', case[2] }, { cp932('2 日本'), 'head' })
      diff.edit(0, 0, { '2 日本' })
      diff.show_comparison()
      diff.navigate(case[1])
      assert.equals(cp932('2 日本\nb\n'), diff.stage())
    end)
  end
end)
