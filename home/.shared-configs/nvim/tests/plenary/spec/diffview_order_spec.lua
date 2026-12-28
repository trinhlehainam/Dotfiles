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

  local function two_panes(commit_line)
    vim.bo[diff.working].fileencoding = 'utf-8'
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
