-- Use Diffview's real range write, hash-object and update-index. A fresh
-- repository per case isolates Git attributes, file modes and index bytes.
local api = vim.api
local M = {}

function M.cp932(text)
  return assert(vim.iconv(text, 'utf-8', 'cp932'))
end

function M.new()
  local original_rtp = vim.o.runtimepath
  local plugin = vim.env.DIFFVIEW_DIR or (vim.fn.stdpath('data') .. '/lazy/diffview-plus.nvim')
  assert.equals(1, vim.fn.isdirectory(plugin), 'Diffview-plus missing; set DIFFVIEW_DIR')
  vim.opt.runtimepath:append(vim.fs.abspath(plugin))
  require('diffview').setup({})

  local diff = { repo = vim.fn.tempname(), path = 'case.txt' }
  vim.fn.mkdir(diff.repo)

  function diff.git(...)
    local result = vim.system({ 'git', ... }, { cwd = diff.repo }):wait()
    assert.equals(0, result.code, result.stderr)
    return result.stdout
  end

  diff.git('init', '-q', '--template=')
  local err, adapter = require('diffview.vcs.adapters.git').GitAdapter.create(diff.repo, {})
  assert.is_nil(err)
  diff.working = api.nvim_create_buf(false, false)
  diff.index = api.nvim_create_buf(false, true)
  vim.bo[diff.index].buftype = 'acwrite'
  api.nvim_create_autocmd('BufWriteCmd', {
    buffer = diff.index,
    nested = true,
    callback = function()
      adapter:stage_index_file({ bufnr = diff.index, path = diff.path, rev = { stage = 0 } })
    end,
  })

  function diff.close()
    if diff.base then
      api.nvim_buf_delete(diff.base, { force = true })
    end
    api.nvim_buf_delete(diff.index, { force = true })
    api.nvim_buf_delete(diff.working, { force = true })
    vim.fn.delete(diff.repo, 'rf')
    vim.o.runtimepath = original_rtp
  end

  function diff.show_comparison(commit)
    local view = { adapter = adapter }
    if commit then
      view.cur_layout = { a = { file = { bufnr = commit } } }
    end
    local ctx = { path = diff.path, toplevel = diff.repo, symbol = commit and 'b' or 'a' }
    require('features.diffview_files').prepare(diff.index, ctx, view)
  end

  function diff.prepare_index(commit_lines)
    if commit_lines then
      diff.base = api.nvim_create_buf(false, true)
      api.nvim_buf_set_lines(diff.base, 0, -1, false, commit_lines)
      vim.bo[diff.base].modified = false
      vim.bo[diff.base].modifiable = false
      require('features.diffview_files').prepare(diff.base)
    end
    diff.show_comparison(commit_lines and diff.base)
  end

  function diff.load_index(bytes, lines, commit_lines)
    api.nvim_buf_set_name(diff.working, diff.repo .. '/' .. diff.path)
    api.nvim_buf_set_name(diff.index, 'diffview://repo/:0:/' .. diff.path)
    local file = assert(io.open(diff.repo .. '/' .. diff.path, 'wb'))
    file:write(bytes)
    file:close()
    -- Preserve the fixture bytes independently of the writer's Git settings.
    diff.git('-c', 'core.autocrlf=false', '--literal-pathspecs', 'add', '--', diff.path)
    api.nvim_buf_set_lines(diff.index, 0, -1, false, lines)
    vim.bo[diff.index].modified = false
    diff.prepare_index(commit_lines)
  end

  function diff.stage(lines)
    api.nvim_buf_call(diff.index, function()
      if lines then
        api.nvim_buf_set_lines(diff.index, 0, -1, false, lines)
      end
      vim.cmd('silent write')
    end)
    return diff.git('show', ':' .. diff.path)
  end

  -- A refused write must preserve both the Git index and the pending edits.
  function diff.refuses(message)
    local original = diff.git('show', ':' .. diff.path)
    local ok, err = pcall(diff.stage)
    assert.is_false(ok)
    assert.matches(message, err)
    assert.equals(original, diff.git('show', ':' .. diff.path))
    assert.is_true(vim.bo[diff.index].modified)
  end

  -- Copy a CP932 commit hunk, then show the UTF-8 working file.
  function diff.copy_commit_hunk(levels)
    local cp932 = M.cp932('日本')
    vim.bo[diff.working].fileencoding = 'utf-8'
    api.nvim_buf_set_lines(diff.working, 0, -1, false, { '追加', 'rest' })
    diff.load_index('rest\n', { 'rest' }, { cp932, 'rest' })
    vim.bo[diff.index].undolevels = levels
    api.nvim_buf_set_lines(diff.index, 0, 0, false, api.nvim_buf_get_lines(diff.base, 0, 1, false))
    diff.show_comparison()
    return cp932
  end

  -- Start a fresh undo block, just as returning to the editor would.
  function diff.edit(first, last, lines)
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_set_lines(diff.index, first, last, false, lines)
  end

  function diff.normal(command)
    vim.bo[diff.index].undolevels = vim.bo[diff.index].undolevels
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent normal! ' .. vim.keycode(command))
    end)
  end

  function diff.navigate(command)
    api.nvim_buf_call(diff.index, function()
      vim.cmd('silent ' .. command)
    end)
  end

  return diff
end

return M
