local M = {}
local cache = {}

local function stamp(path)
  local stat = vim.uv.fs_stat(path)
  if stat then
    return { stat.ino, stat.size, stat.mtime.sec, stat.mtime.nsec }
  end
end

-- Count each zero-context hunk as lualine does. Stream the patch so even a complete rewrite
-- of a large file never needs a second copy of its contents in memory.
local function read_diff(buf, entry)
  local counts = { added = 0, modified = 0, removed = 0 }
  local tail = ''
  local read_error = false
  local function collect(err, chunk)
    if err then
      read_error = true
    end
    if not chunk then
      return
    end
    local data = tail .. chunk
    -- A header may straddle two reads. Only its four numbers matter, not the trailing text.
    tail = data:sub(-100):match('\n[^\n]*$') or ''
    for old, new in data:sub(1, #data - #tail):gmatch('\n@@ %-%d+,?(%d*) %+%d+,?(%d*) @@') do
      local before, after = tonumber(old) or 1, tonumber(new) or 1
      local changed = math.min(before, after)
      counts.modified = counts.modified + changed
      counts.added = counts.added + after - changed
      counts.removed = counts.removed + before - changed
    end
  end

  local cmd = {
    'git',
    '--no-optional-locks',
    '--literal-pathspecs',
    'diff',
    '--no-color',
    '--no-ext-diff',
    '--no-textconv',
    '-U0',
    '--',
    vim.fs.basename(entry.path),
  }
  local started = pcall(
    vim.system,
    cmd,
    { cwd = vim.fs.dirname(entry.path), stdout = collect, timeout = 10000 },
    vim.schedule_wrap(function(result)
      if cache[buf] ~= entry then
        return
      end
      if read_error or result.code ~= 0 or (result.signal or 0) ~= 0 then
        entry.failed = true
        return
      end
      if counts.added + counts.modified + counts.removed > 0 then
        entry.counts = counts
      end
      require('lualine').refresh()
    end)
  )
  if not started then
    entry.failed = true
  end
end

-- Gitsigns skips files over 40,000 lines. Raising that limit can stall typing for 240 ms.
-- Only these buffers need a saved-file diff, invalidated by a write or an index change.
local function refresh(buf, force)
  if
    vim.api.nvim_buf_line_count(buf) <= 40000
    or vim.bo[buf].buftype ~= ''
    or vim.b[buf].gitsigns_status_dict
  then
    cache[buf] = nil
    return
  end
  local path = vim.api.nvim_buf_get_name(buf)
  if path == '' then
    return
  end
  -- The branch component already resolves .git files for submodules and linked worktrees.
  local ok, branch = pcall(require, 'lualine.components.branch.git_branch')
  -- It walks parent directories using the platform separator, even with 'shellslash' set.
  local parent = vim.fs.dirname(path):gsub('/', package.config:sub(1, 1))
  local dir = ok and branch.find_git_dir and branch.find_git_dir(parent)
  if not dir then
    return
  end
  local key = { path, stamp(path), stamp(vim.env.GIT_INDEX_FILE or dir .. '/index') }
  local previous = cache[buf]
  local attempt = 1
  if not force and previous and vim.deep_equal(previous.key, key) then
    -- Retry a failed Git read on later events, at most twice for unchanged inputs.
    -- Pending reads and successful empty diffs both stay cached.
    if not previous.failed or previous.attempt >= 3 then
      return
    end
    attempt = previous.attempt + 1
  end
  local entry = { path = path, key = key, attempt = attempt }
  cache[buf] = entry
  read_diff(buf, entry)
end

function M.setup()
  local group = vim.api.nvim_create_augroup('dotfiles-statusline-diff', { clear = true })
  vim.api.nvim_create_autocmd(
    { 'BufEnter', 'BufWritePost', 'BufReadPost', 'FocusGained', 'CursorHold' },
    {
      group = group,
      callback = function(event)
        refresh(event.buf, event.event == 'BufWritePost')
      end,
    }
  )
  vim.api.nvim_create_autocmd({ 'BufUnload', 'BufFilePre' }, {
    group = group,
    callback = function(event)
      cache[event.buf] = nil
    end,
  })
  refresh(vim.api.nvim_get_current_buf())
  return function()
    local status = vim.b.gitsigns_status_dict
    if status then
      return { added = status.added, modified = status.changed, removed = status.removed }
    end
    local entry = cache[vim.api.nvim_get_current_buf()]
    return entry and entry.counts
  end
end

return M
