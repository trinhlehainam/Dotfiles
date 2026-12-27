local api = vim.api
local fixture = require('diffview_fixture')

describe('Diffview index history', function()
  local diff

  before_each(function()
    diff = fixture.new()
  end)

  after_each(function()
    diff.close()
  end)

  it('keeps a complete UTF-8 transfer when the only Japanese line moved', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    api.nvim_buf_set_lines(
      diff.index,
      0,
      -1,
      false,
      api.nvim_buf_get_lines(diff.working, 0, -1, false)
    )
    diff.prepare_index({ cp932, 'base' })
    assert.equals('new\nあ\n', diff.stage())
  end)

  it('keeps the commit encoding after moving duplicate lines and undoing a later edit', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    -- Both comparisons show the same text, but the commit uses CP932.
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ', 'あ' })
    diff.load_index('あ\nあ\nold\n', { 'あ', 'あ', 'old' }, { 'new', cp932, cp932 })
    api.nvim_buf_set_lines(
      diff.index,
      0,
      -1,
      false,
      api.nvim_buf_get_lines(diff.base, 0, -1, false)
    )
    diff.show_comparison()
    api.nvim_buf_call(diff.index, function()
      -- End the first undo block, as returning to the editor would.
      vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
      vim.cmd([[call append(0, 'extra')]])
    end)
    diff.show_comparison(diff.base)
    diff.show_comparison()
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent undo')
    end)
    assert.equals('new\n' .. cp932 .. '\n' .. cp932 .. '\n', diff.stage())
  end)

  local function check_fresh_copy(middle)
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local restored = vim.iconv(middle, 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あ', middle, 'x' })
    diff.load_index(cp932 .. '\nold\nx\n', { cp932, 'old', 'x' }, { cp932, restored, 'y' })
    -- Restore only the middle line from the commit. Undo the restore, then
    -- take the same text from the working file as a new, complete transfer.
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { middle })
    diff.show_comparison()
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent undo')
    end)
    assert.is_false(vim.bo[diff.index].modified)
    assert.equals('あ\n' .. middle .. '\nx\n', diff.stage({ 'あ', middle, 'x' }))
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
      vim.bo[diff.working].fileencoding = 'utf-8'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あ' })
      diff.load_index('old\n', { 'old' })
      api.nvim_buf_set_lines(diff.index, 0, -1, false, { 'あ' })
      diff.prepare_index({ vim.iconv('い', 'utf-8', 'cp932') })
      vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
      api.nvim_buf_set_lines(diff.index, 0, -1, false, { 'い' })
      diff.show_comparison()
      diff.show_comparison(diff.base)
      api.nvim_buf_call(diff.index, function()
        vim.cmd('silent undo')
      end)
      assert.equals('あ\n', diff.stage())
    end
  )

  local function navigate(command)
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent ' .. command)
    end)
  end

  it('restores the original source on redo after revisiting a clean index', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'rest' })
    diff.load_index('old\nrest\n', { 'old', 'rest' }, { cp932, 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { '日本' })
    diff.show_comparison()
    navigate('undo')
    assert.is_false(vim.bo[diff.index].modified)
    diff.show_comparison(diff.base)
    diff.show_comparison()
    navigate('redo')
    assert.equals(cp932 .. '\nrest\n', diff.stage())
    -- A write can change the index baseline while redo is still possible.
    navigate('undo')
    assert.equals('old\nrest\n', diff.stage())
    navigate('redo')
    assert.equals(cp932 .. '\nrest\n', diff.stage())
  end)

  it('remembers a commit hunk undone before the first comparison switch', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index('rest\n', { 'rest' }, { cp932, 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    navigate('undo')
    diff.show_comparison()
    navigate('redo')
    assert.equals(cp932 .. '\nrest\n', diff.stage())
  end)

  it('does not trust a redone hunk after the working file was read again as CP932', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'rest' })
    diff.load_index('rest\n', { 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    navigate('undo')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { vim.iconv('日本', 'cp932', 'utf-8') })
    diff.show_comparison()
    navigate('redo')
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('reading changed', err)
    assert.equals('rest\n', diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('keeps the commit reading when only an ASCII hunk completes a working match', function()
    local function cp932(text)
      return vim.iconv(text, 'utf-8', 'cp932')
    end
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'い', 'gap', 'new', 'う' })
    diff.load_index(
      cp932('あ\ngap\nold\nう\n'),
      { cp932('あ'), 'gap', 'old', cp932('う') },
      { cp932('い'), 'gap', 'old', cp932('う') }
    )
    api.nvim_buf_set_lines(diff.index, 0, 1, false, { 'い' })
    diff.show_comparison()
    -- :diffget touches only this line, even with a range of %.
    api.nvim_buf_set_lines(diff.index, 2, 3, false, { 'new' })
    assert.equals(cp932('い\ngap\nnew\nう\n'), diff.stage())
  end)

  it('preserves UTF-8 across an ASCII-only edit beside a CP932 file', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あ', 'new', 'う' })
    diff.load_index('あ\nold\nう\n', { 'あ', 'old', 'う' })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'new' })
    assert.equals('あ\nnew\nう\n', diff.stage())
  end)

  it('lets a full working copy replace a matching hunk restored from the commit', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local japanese = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ', '日本' })
    diff.load_index(cp932 .. '\nx\n', { cp932, 'x' }, { cp932, japanese, 'base' })
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '日本' })
    diff.show_comparison()
    assert.equals('new\nあ\n日本\n', diff.stage({ 'new', 'あ', '日本' }))
  end)

  it('allows a complete commit restore after taking a matching working hunk', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local added = vim.iconv('追加', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あ', '追加', 'x', 'tail' })
    diff.load_index(cp932 .. '\nx\n', { cp932, 'x' })
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '追加' })
    diff.prepare_index({ cp932, added, 'base' })
    api.nvim_buf_set_lines(diff.index, 0, -1, false, { 'あ', '追加', 'base' })
    diff.show_comparison()
    assert.equals(cp932 .. '\n' .. added .. '\nbase\n', diff.stage())
  end)

  it('preserves the index encoding when the final edit restores the original text', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local original = cp932 .. '\r\nold\r\n'
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あ', 'old' })
    diff.load_index(original, { cp932, 'old' })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'temporary' })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'old' })
    assert.is_true(vim.bo[diff.index].modified)
    assert.equals(original, diff.stage())
  end)

  it('refuses a full conversion if its source was reloaded after switching panes', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    local original = cp932 .. '\nold\n'
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ' })
    diff.load_index(original, { cp932, 'old' })
    api.nvim_buf_set_lines(diff.index, 0, -1, false, { 'new', 'あ' })
    diff.prepare_index({ cp932, 'base' })
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'い' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('source changed', err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('keeps the canonical UTF-8 index when Git converts a changed working file', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new', 'あ' })
    diff.load_index('あ\nold\n', { 'あ', 'old' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    api.nvim_buf_set_lines(diff.index, 0, -1, false, { 'new', 'あ' })
    diff.prepare_index({ 'あ', 'base' })
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'newer', 'あ' })
    assert.equals('new\nあ\n', diff.stage())
  end)

  it('rejects a partial CP932 write when Git now requires a UTF-8 index', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    local original = cp932 .. '\nold\nrest\n'
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'new', 'other' })
    diff.load_index(original, { cp932, 'old', 'rest' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'new' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
    -- A complete copy can safely use Git's canonical encoding.
    assert.equals('日本\nnew\nother\n', diff.stage({ '日本', 'new', 'other' }))
  end)

  it('refuses to re-encode untouched lines when undo follows a new Git conversion rule', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'new', 'other' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'new' })
    local saved = cp932 .. '\nnew\n'
    assert.equals(saved, diff.stage())
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    navigate('undo')
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals(saved, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  local function copy_commit_hunk(levels)
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index('rest\n', { 'rest' }, { cp932, 'rest' })
    vim.bo[diff.index].undolevels = levels
    api.nvim_buf_set_lines(diff.index, 0, 0, false, api.nvim_buf_get_lines(diff.base, 0, 1, false))
    diff.show_comparison()
    return cp932
  end

  it('keeps the commit hunk encoding across a switch with undo disabled', function()
    local cp932 = copy_commit_hunk(-1)
    assert.equals(cp932 .. '\nrest\n', diff.stage())
  end)

  it('keeps a hunk after an ASCII edit prunes its undo entry', function()
    local cp932 = copy_commit_hunk(0)
    vim.bo[diff.index].undolevels = 0 -- Start the next undo block.
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'new' })
    assert.equals(cp932 .. '\nnew\n', diff.stage())
  end)

  it('keeps a pruned hunk when undo removes only the later ASCII edit', function()
    local cp932 = copy_commit_hunk(0)
    vim.bo[diff.index].undolevels = 0
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'new' })
    diff.show_comparison(diff.base)
    diff.show_comparison()
    navigate('undo')
    assert.equals(cp932 .. '\nrest\n', diff.stage())
  end)

  it('keeps a redone hunk when newer edits prune it before the next write', function()
    local cp932 = copy_commit_hunk(1)
    navigate('undo')
    navigate('redo')
    for _, line in ipairs({ 'one', 'two' }) do
      vim.bo[diff.index].undolevels = 1
      api.nvim_buf_set_lines(diff.index, 1, 2, false, { line })
    end
    assert.equals(cp932 .. '\ntwo\n', diff.stage())
  end)

  it('keeps the copied encoding across two undos after a comparison switch', function()
    local cp932 = copy_commit_hunk(1)
    for _, line in ipairs({ 'one', 'two' }) do
      vim.bo[diff.index].undolevels = 1
      api.nvim_buf_set_lines(diff.index, 1, 2, false, { line })
    end
    -- The switch sees both edits together. The original copy has been pruned.
    diff.show_comparison(diff.base)
    diff.show_comparison()
    navigate('undo')
    navigate('undo')
    assert.equals(cp932 .. '\nrest\n', diff.stage())
  end)

  it('uses the new source when a fresh copy prunes an undone hunk', function()
    copy_commit_hunk(0)
    navigate('undo')
    assert.is_false(vim.bo[diff.index].modified)
    api.nvim_buf_set_lines(diff.working, 0, 1, false, { '日本' })
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    assert.equals('日本\nrest\n', diff.stage())
  end)

  it('recognizes a complete replacement with undo disabled', function()
    local cp932 = vim.iconv('あ', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'あ', 'new' })
    diff.load_index(cp932 .. '\nold\n', { cp932, 'old' }, { cp932, 'base' })
    vim.bo[diff.index].undolevels = -1
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'base' })
    diff.show_comparison()
    assert.equals('あ\nnew\n', diff.stage({ 'あ', 'new' }))
  end)

  it('refuses incompatible hunks even with undo disabled', function()
    copy_commit_hunk(-1)
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '追加' })
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('cannot combine', err)
    assert.equals('rest\n', diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('can take a CP932 hunk after restoring an ASCII line in the staged comparison', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'one', '追加', 'kept' })
    diff.load_index('one\nkept\n', { 'one', 'kept' }, { 'one', 'keep' })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'keep' })
    diff.prepare_index()
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '追加' })
    assert.equals(vim.iconv('one\n追加\nkeep\n', 'utf-8', 'cp932'), diff.stage())
  end)

  it(
    'uses the original source for a pending non-ASCII hunk, then follows the current view',
    function()
      vim.bo[diff.working].fileencoding = 'cp932'
      api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
      diff.load_index('rest\n', { 'rest' }, { '日本', 'rest' })
      api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
      diff.prepare_index()
      assert.equals('日本\nrest\n', diff.stage())
      assert.equals(vim.iconv('追加\nrest\n', 'utf-8', 'cp932'), diff.stage({ '追加', 'rest' }))
    end
  )

  it('keeps the first hunk editable and refuses a partial conversion on the next write', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    diff.prepare_index()
    local ok, err = pcall(diff.stage, { '日本', '追加', 'rest' })
    assert.is_false(ok)
    assert.matches('cannot combine', err)
    assert.equals('rest\n', diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
    diff.show_comparison(diff.base)
    assert.is_false(pcall(diff.stage))
    assert.equals('日本\nrest\n', diff.stage({ '日本', 'rest' }))
    diff.show_comparison()
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '追加' })
    ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('partial change', err)
    assert.equals('日本\nrest\n', diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end)

  it('forgets an undone hunk from a closed comparison before the next transfer', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    api.nvim_buf_call(diff.index, function()
      vim.cmd([[call append(0, '日本')]])
    end)
    diff.show_comparison()
    api.nvim_buf_delete(diff.base, { force = true })
    diff.base = nil
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent undo')
    end)
    assert.is_false(vim.bo[diff.index].modified)
    assert.equals(vim.iconv('追加\nrest\n', 'utf-8', 'cp932'), diff.stage({ '追加', 'rest' }))
  end)

  it('allows text from both comparisons when they use the same encoding', function()
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index('rest\n', { 'rest' }, { '日本', 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    diff.prepare_index()
    api.nvim_buf_set_lines(diff.index, 1, 1, false, { '追加' })
    diff.show_comparison(diff.base)
    assert.equals('日本\n追加\nrest\n', diff.stage())
  end)

  it('restores the original CP932 bytes when undo crosses a write', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'rest' })
    diff.load_index(cp932 .. '\nrest\n', { cp932, 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals('rest\n', diff.stage())
    navigate('undo')
    assert.equals(cp932 .. '\nrest\n', diff.stage())
    navigate('redo')
    assert.equals('rest\n', diff.stage())
  end)

  it('restores a previously written UTF-8 change beside a CP932 working file', function()
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { 'new' })
    diff.load_index('日本\nold\n', { '日本', 'old' })
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'new' })
    assert.equals('日本\nnew\n', diff.stage())
    -- Start a separate undo block, just as two interactive commands would.
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals('new\n', diff.stage())
    navigate('undo')
    assert.equals('日本\nnew\n', diff.stage())
  end)

  -- Delete a UTF-8 line and copy the same text back from the CP932 working file.
  local function revisit_identical_text()
    local cp932 = vim.iconv('日本\nrest\n', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'cp932'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'rest' })
    diff.load_index('日本\nrest\n', { '日本', 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals('rest\n', diff.stage())
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    assert.equals(cp932, diff.stage())
    navigate('undo 0')
    assert.same({ '日本', 'rest' }, api.nvim_buf_get_lines(diff.index, 0, -1, false))
    return cp932
  end

  it('requires a full match to convert an unchanged CP932 index after undo', function()
    local cp932 = revisit_identical_text()
    api.nvim_buf_set_lines(diff.working, 2, 2, false, { 'unstaged' })
    vim.fn.writefile({ '*.txt working-tree-encoding=CP932' }, diff.repo .. '/.gitattributes')
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches('working%-tree%-encoding', err)
    assert.equals(cp932, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)

    api.nvim_buf_set_lines(diff.working, 2, 3, false, {})
    assert.equals('日本\nrest\n', diff.stage())
  end)

  it('keeps the current bytes on an unchanged write and the original bytes for undo', function()
    local cp932 = revisit_identical_text()
    assert.equals(cp932, diff.stage())
    navigate('redo')
    assert.equals('rest\n', diff.stage())
    navigate('undo')
    assert.equals('日本\nrest\n', diff.stage())
  end)

  it('restores the bytes removed by a new deletion from the same undo point', function()
    local cp932 = revisit_identical_text()
    assert.equals(cp932, diff.stage())
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals('rest\n', diff.stage())
    navigate('undo')
    assert.equals(cp932, diff.stage())
  end)

  it('leaves Japanese text untouched when undoing a new ASCII edit', function()
    local cp932 = revisit_identical_text()
    api.nvim_buf_set_lines(diff.index, 1, 2, false, { 'edit' })
    assert.equals(vim.iconv('日本\nedit\n', 'utf-8', 'cp932'), diff.stage())
    navigate('undo')
    assert.equals(cp932, diff.stage())
  end)

  it('keeps the original encoding of a saved edit for redo', function()
    local cp932 = vim.iconv('日本\nrest\n', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '日本', 'rest' })
    diff.load_index('rest\n', { 'rest' })
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    assert.equals('日本\nrest\n', diff.stage())
    local first = vim.fn.undotree(diff.index).seq_cur
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_set_lines(diff.index, 0, 1, false, {})
    assert.equals('rest\n', diff.stage())
    vim.bo[diff.working].fileencoding = 'cp932'
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_set_lines(diff.index, 0, 0, false, { '日本' })
    assert.equals(cp932, diff.stage())
    navigate('undo ' .. first)
    assert.equals(cp932, diff.stage())
    navigate('undo 0')
    assert.equals('rest\n', diff.stage())
    navigate('redo')
    assert.equals('日本\nrest\n', diff.stage())
  end)

  it('does not reuse the initial encoding after undo history is pruned', function()
    local cp932 = vim.iconv('日本', 'utf-8', 'cp932')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index(cp932 .. '\nrest\n', { cp932, 'rest' })
    for _, text in ipairs({ '追加', 'one', 'two' }) do
      vim.bo[diff.index].undolevels = 1
      api.nvim_buf_set_lines(diff.index, 0, 1, false, { text })
    end
    assert.equals('two\nrest\n', diff.stage())
    navigate('undo')
    navigate('undo')
    assert.equals('追加\nrest\n', diff.stage())
  end)
end)
