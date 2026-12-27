-- Diffview supplies lines, but staging writes bytes. Keep index-only metadata
-- on the virtual buffer and leave the user's working buffer untouched.
local api = vim.api
local M = {}
local BOM = '\239\187\191'

-- Validate Unicode scalar values directly. Converting invalid UTF-8 to UTF-16
-- and back can leave a misaligned byte sequence that crashes Neovim.
local valid_utf8 = (vim.lpeg.utfR(0, 0xD7FF) + vim.lpeg.utfR(0xE000, 0x10FFFF)) ^ 0 * -1

local function is_sjis(encoding)
  return encoding == 'cp932' or encoding == 'sjis' or encoding == 'shift_jis'
end

local function is_ascii(text)
  return not text:find('[\128-\255]')
end

local function buffer_text(bufnr)
  return table.concat(api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n')
end

local function decode_cp932(text)
  local converted = vim.iconv(text, 'cp932', 'utf-8')
  local exact = converted and vim.iconv(converted, 'utf-8', 'cp932') == text
  return converted or text, exact
end

-- Short UTF-8 strings can also survive a CP932 round trip. Prefer UTF-8.
local function decode(text)
  if is_ascii(text) then
    return 'ascii', text, true
  end
  if valid_utf8:match(text) then
    return 'utf-8', text, true
  end
  return 'cp932', decode_cp932(text)
end

---@class dotfiles.IndexFile
---@field path string
---@field toplevel string
---@field git string[] Includes the adapter's options for :DiffviewOpen -C
---@field encoding 'ascii'|'utf-8'|'cp932' Encoding of the last successfully staged blob
---@field working? integer
---@field tick? integer
---@field fenc? string
---@field base? integer Read-only commit pane opposite a staged change

-- During a layout change the main window may still show the previous file.
-- bufnr() resolves file identity (including symlinks) but can also match a
-- pattern. Verify its candidate rather than scanning every loaded buffer.
local function working_buffer(file)
  local path = vim.fs.joinpath(file.toplevel, file.path)
  local buf = vim.fn.bufnr(path)
  if buf < 1 or not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= '' then
    return
  end
  local name = api.nvim_buf_get_name(buf)
  if name == path or vim.fs.normalize(name, { expand_env = false }) == path then
    return buf
  end
  local real = vim.uv.fs_realpath(path)
  if real and vim.uv.fs_realpath(name) == real then
    return buf
  end
end

-- Binary stdout is essential here. text=true translates CRLF before we see it.
local function git(file, ...)
  local command = vim.list_extend(vim.deepcopy(file.git), { '--literal-pathspecs', ... })
  local result = vim.system(command, { cwd = file.toplevel }):wait()
  if result.code ~= 0 then
    error('Diffview could not check ' .. file.path .. ' — ' .. vim.trim(result.stderr), 0)
  end
  return result.stdout
end

local function git_converts(file)
  local attr = git(file, 'check-attr', 'working-tree-encoding', '--', file.path)
  local value = assert(vim.trim(attr):match('%S+$'), 'Missing working-tree-encoding result')
  return value ~= 'unspecified' and value ~= 'unset'
end

local function non_ascii_lines(bufnr)
  local lines = {}
  for _, line in ipairs(api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    if not is_ascii(line) then
      lines[line] = true
    end
  end
  return lines
end

-- The working pane may open after the index. Prefer CP932 only if its reading
-- of an unchanged non-ASCII line agrees with that pane and UTF-8 does not.
local function matching_cp932(bufnr, working)
  local raw = buffer_text(bufnr)
  local decoded, exact = decode_cp932(raw)
  if not exact then
    return
  end
  local lines = non_ascii_lines(working)
  local function matches(text)
    for line in text:gmatch('[^\n]+') do
      if lines[line] then
        return true
      end
    end
  end
  if matches(decoded) and not matches(raw) then
    return decoded
  end
end

-- A cached diff can restore one of several deleted hunks. Only infer the
-- commit's encoding when it accounts for every non-ASCII line being staged.
local function restored_from(base, staged)
  local lines = non_ascii_lines(base)
  for line in staged:gmatch('[^\n]+') do
    if not is_ascii(line) and not lines[line] then
      return false
    end
  end
  return true
end

-- Clear the plugin's initial undo entry. Otherwise u followed by :w stages an empty file.
local function reset_index(bufnr, last, lines)
  local bo = vim.bo[bufnr]
  local levels = bo.undolevels
  bo.undolevels = -1
  api.nvim_buf_set_lines(bufnr, 0, last, false, lines)
  bo.undolevels = levels
  bo.modified = false
end

local function check_conversion(bufnr, file, encoding, working_text)
  local staged = buffer_text(bufnr)
  -- Converting unchanged lines would stage edits outside the selected hunks.
  if file.encoding ~= 'ascii' and file.encoding ~= encoding and staged ~= working_text then
    error('Diffview cannot convert a partial change. Stage the whole file from the file panel.', 0)
  end
  if is_ascii(staged) then
    return 'ascii'
  end
  -- An ASCII-only index has no encoding clue of its own.
  local base = file.base
  if
    file.encoding == 'ascii'
    and base
    and api.nvim_buf_is_loaded(base)
    and vim.b[base].diffview_decoded == 'cp932'
    and restored_from(base, staged)
    and not git_converts(file)
  then
    encoding = 'cp932'
  end
  if encoding == 'cp932' then
    local encoded = vim.iconv(staged, 'utf-8', 'cp932')
    if not encoded or vim.iconv(encoded, 'cp932', 'utf-8') ~= staged then
      error('Diffview cannot stage this text losslessly as CP932.', 0)
    end
  end
  return encoding
end

-- Recheck before every write. The working text, encoding or Git attributes
-- may have changed since the last display.
local function set_encoding(bufnr, file, writing)
  local working = working_buffer(file)
  local fenc = working and vim.bo[working].fileencoding
  local tick = working and api.nvim_buf_get_changedtick(working)
  if
    not writing
    and file.working == (working or -1)
    and file.fenc == fenc
    and file.tick == tick
  then
    return
  end
  local cp932 = file.encoding == 'cp932'
  local text
  if is_sjis(fenc) then
    cp932 = not git_converts(file)
    if cp932 and not writing and file.encoding == 'utf-8' and not vim.bo[bufnr].bomb then
      local decoded = matching_cp932(bufnr, working)
      if decoded then
        reset_index(bufnr, -1, vim.split(decoded, '\n', { plain = true }))
        file.encoding = 'cp932'
      end
    end
  elseif cp932 and (fenc == 'utf-8' or fenc == '') then
    text = buffer_text(working)
    cp932 = is_ascii(text)
  end
  local encoding = cp932 and 'cp932' or 'utf-8'
  local saved = file.encoding
  if writing then
    if vim.bo[bufnr].modified then
      if file.encoding ~= 'ascii' and file.encoding ~= encoding then
        text = text or buffer_text(working)
      end
      saved = check_conversion(bufnr, file, encoding, text)
      if saved ~= 'ascii' then
        encoding = saved
      end
    elseif file.encoding ~= 'ascii' then
      -- An explicit :write with no edits must leave the original bytes alone.
      encoding = file.encoding
    end
  end
  -- Neovim omits the BOM when writing CP932, even for an ASCII-only payload.
  if vim.bo[bufnr].bomb then
    if writing and saved == 'cp932' then
      error('Diffview cannot remove the UTF-8 BOM. Stage the whole file from the file panel.', 0)
    end
    encoding = 'utf-8'
  end
  vim.bo[bufnr].fileencoding = encoding
  file.working, file.fenc, file.tick = working or -1, fenc, tick
  vim.b[bufnr].diffview_index = file
  return saved
end

local function load_index(bufnr, file)
  local bytes = git(file, 'cat-file', 'blob', ':0:' .. file.path)
  local bo = vim.bo[bufnr]
  bo.bomb = vim.startswith(bytes, BOM)
  if bo.bomb then
    bytes = bytes:sub(#BOM + 1)
  end
  bo.fixendofline = false
  bo.endofline = vim.endswith(bytes, '\n')
  local dos = bytes:find('\r\n', 1, true) ~= nil
  if dos and (bytes:sub(1, 1) == '\n' or bytes:find('[^\r]\n')) then
    error(
      'Diffview cannot preserve mixed line endings. Stage the whole file from the file panel.',
      0
    )
  end
  bo.fileformat = dos and 'dos' or 'unix'
  local encoding, text, exact = decode(bytes)
  file.encoding = encoding
  if encoding == 'cp932' then
    text = text:gsub('\r\n', '\n'):gsub('\n$', '')
    reset_index(bufnr, -1, vim.split(text, '\n', { plain = true }))
  else
    local first = api.nvim_buf_get_lines(bufnr, 0, 1, false)
    if bo.bomb then
      first[1] = first[1]:gsub('^' .. BOM, '')
    end
    reset_index(bufnr, 1, first)
  end
  assert(exact, 'Diffview cannot round-trip the original CP932 bytes. Staging is disabled.')
  set_encoding(bufnr, file, false)
end

-- Diffview-plus 0.40 hashes a temporary file and then looks up and writes
-- one stage-0 entry. Keep these changes local to that write.
local function index_writer(adapter)
  return setmetatable({
    exec_sync = function(_, args, opts)
      if args[1] == '--literal-pathspecs' and args[2] == 'hash-object' and args[3] == '-w' then
        -- Index bytes have already been converted. Avoid a second pass through core.autocrlf.
        table.insert(args, 4, '--no-filters')
      elseif args[3] == 'ls-files' and args[4] == '--stage' then
        -- A pattern like [1].txt can otherwise borrow the executable bit from 1.txt.
        args = { '--literal-pathspecs', 'ls-files', '--stage', '--', args[5] }
      elseif args[1] == 'update-index' and args[2] == '--index-info' then
        -- The line-based writer interprets quotes and newlines in the path.
        -- Pass a single stage-0 entry as one argument, preserving the literal name.
        local mode, hash, path = opts.writer:match('^(%d+) (%x+) 0\t(.+)$')
        if path then
          args = { 'update-index', '--cacheinfo', mode .. ',' .. hash .. ',' .. path }
          opts = opts.cwd
        end
      end
      return adapter:exec_sync(args, opts)
    end,
  }, { __index = adapter })
end

-- Diffview dispatches BufWritePre itself. An error there can reach Neovim
-- after update-index. Validate at the adapter boundary, before any Git write.
local guarded = setmetatable({}, { __mode = 'k' })
local function guard_write(adapter)
  if guarded[adapter] then
    return -- One override per view, shared by all its index buffers.
  end
  local stage = assert(adapter.stage_index_file)
  local writer = index_writer(adapter)
  function adapter:stage_index_file(entry)
    local bufnr = entry.bufnr
    local file = vim.b[bufnr].diffview_index
    assert(file, 'Diffview cannot safely write this index buffer')
    local encoding = set_encoding(bufnr, file, true)
    local result = stage(writer, entry)
    if api.nvim_buf_is_valid(bufnr) and not vim.bo[bufnr].modified then
      file.encoding = encoding
      vim.b[bufnr].diffview_index = file
    end
    return result
  end
  guarded[adapter] = true
end

local function prepare_index(bufnr, ctx, view)
  local adapter = assert(view and view.adapter, 'Diffview Git adapter unavailable')
  local base = ctx.symbol == 'b' and vim.tbl_get(view, 'cur_layout', 'a', 'file', 'bufnr') or nil
  local file = vim.b[bufnr].diffview_index
  if file then
    if file.base ~= base then
      file.base = base
      vim.b[bufnr].diffview_index = file
    end
    set_encoding(bufnr, file, false)
    return
  end
  guard_write(adapter)
  load_index(bufnr, {
    path = ctx.path,
    toplevel = ctx.toplevel,
    git = adapter:get_command(),
    base = base,
  })
end

---Prepare only virtual buffers. Real files and unsaved staging edits are left alone.
---@param bufnr integer
---@param ctx? {path: string, toplevel: string|false, adapter?: string, symbol?: string, rev?: {stage?: integer}}
---@param view? table
---@param main? integer
function M.prepare(bufnr, ctx, view, main)
  local bo = vim.bo[bufnr]
  if bo.modified or bo.buftype == '' then
    return
  end
  if bo.buftype == 'acwrite' then
    if
      not bo.modifiable
      or not ctx
      or not ctx.toplevel
      or (ctx.adapter and ctx.adapter ~= 'git')
    then
      return
    end
    local ok, err = pcall(prepare_index, bufnr, ctx, view)
    if not ok then
      bo.modifiable = false
      bo.readonly = true
      vim.notify(tostring(err), vim.log.levels.WARN)
    end
    return
  end

  -- Commit and merge panes are read-only. Never reinterpret a working buffer.
  if vim.b[bufnr].diffview_decoded then
    return
  end
  vim.b[bufnr].diffview_decoded = true
  local encoding, text, exact = decode(buffer_text(bufnr))
  if encoding == 'utf-8' and vim.startswith(text, BOM) then
    -- :diffget copies text. The index pane writes its own BOM. In a merge
    -- that conflicts on line one, Git puts the BOM inside the conflict
    -- markers, so the working buffer needs the mark from the selected side.
    local stage = ctx and ctx.rev and ctx.rev.stage
    if stage and stage > 0 then
      local working = ctx.toplevel and working_buffer(ctx)
      if not working or not vim.bo[working].bomb then
        return
      end
    end
    text = text:sub(#BOM + 1)
  elseif encoding ~= 'cp932' or not (exact or (main and is_sjis(vim.bo[main].fileencoding))) then
    return
  end
  local modifiable = bo.modifiable
  bo.modifiable = true
  api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(text, '\n', { plain = true }))
  bo.modified = false
  bo.modifiable = modifiable and exact
  bo.readonly = bo.readonly or not exact
  if exact then
    vim.b[bufnr].diffview_decoded = encoding
  end
end

return M
