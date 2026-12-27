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

---@class dotfiles.IndexTransfer
---@field base? integer
---@field digest? string Text identity within one undo entry
---@field conversion? boolean The whole pane matched a differently encoded source
---@field hunks? {base?: integer, fenc?: string, lines: table<string, integer>}[]

-- Keep undo history in Lua. Storing all the line counts in vim.b would
-- copy them between Lua and Vimscript every time a window is entered.
---@type table<integer, {tick: integer, current: dotfiles.IndexTransfer, changes: table<integer, dotfiles.IndexTransfer>}>
local pending = {}

---@class dotfiles.IndexFile
---@field path string
---@field toplevel string
---@field git string[] Includes the adapter's options for :DiffviewOpen -C
---@field encoding 'ascii'|'utf-8'|'cp932' Encoding of the last successfully staged blob
---@field explicit_cp932? boolean The user selected CP932 for this pane
---@field source? integer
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

-- A cached diff restores from the commit, even if the working copy happens
-- to be open in another window with a different encoding.
local function source_buffer(file, comparison)
  local base = (comparison or file).base
  if base then
    if api.nvim_buf_is_loaded(base) then
      local encoding = vim.b[base].diffview_decoded
      return base, encoding == 'utf-8-bom' and 'utf-8' or encoding
    end
    return
  end
  local working = working_buffer(file)
  return working, working and vim.bo[working].fileencoding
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

-- ASCII edits and deletions need no conversion. Match each remaining
-- non-ASCII line once, in order, so a new duplicate still counts as an edit.
local function keeps_non_ascii(source, staged)
  local next_line = source:gmatch('[^\n]+')
  for line in staged:gmatch('[^\n]+') do
    if not is_ascii(line) then
      repeat
        local original = next_line()
        if not original then
          return false
        end
      until original == line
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

local function set_reference(bufnr, text, exact)
  local bo = vim.bo[bufnr]
  local modifiable = bo.modifiable
  bo.modifiable = true
  api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(text, '\n', { plain = true }))
  bo.modified = false
  bo.modifiable = modifiable and exact
  bo.readonly = bo.readonly or not exact
end

local function read_cp932(bufnr)
  local decoded, exact = decode_cp932(buffer_text(bufnr))
  if not exact then
    error('Diffview cannot read these bytes losslessly as CP932.', 0)
  end
  return decoded
end

-- :diffget copies characters. Read the same bytes alike, including when a
-- cached view attaches a commit to an index buffer that is already open.
local function select_commit_cp932(base)
  local encoding = api.nvim_buf_is_loaded(base) and vim.b[base].diffview_decoded
  if encoding == 'utf-8' and not vim.bo[base].modified then
    set_reference(base, read_cp932(base), true)
    vim.b[base].diffview_decoded = 'cp932'
  elseif encoding ~= 'ascii' and encoding ~= 'cp932' then
    error('Diffview cannot reinterpret the commit pane as CP932.', 0)
  end
end

-- An explicit index reading must not transcode text copied from a working
-- file that Neovim read as UTF-8. Only the user can reload a real buffer.
local function cp932_source_error(file, source, encoding)
  if file.base then
    if encoding ~= 'ascii' and encoding ~= 'cp932' then
      return 'Diffview cannot use this commit as CP932.'
    end
  elseif not source then
    return 'Diffview cannot verify a missing working pane.'
  elseif not is_sjis(encoding) and not is_ascii(buffer_text(source)) then
    return 'Diffview needs a CP932 working pane. Save any edits there before :edit ++enc=cp932.'
  end
end

local function try_selection(action, bufnr)
  local ok, err = pcall(action, bufnr)
  if not ok then
    vim.notify(tostring(err), vim.log.levels.WARN)
  end
end

-- C2 A2 can mean ¢ or ﾂ｢. Even identical working bytes cannot settle which
-- text the index represents. Reinterpret the clean pane only on request.
local function select_cp932(bufnr)
  local file = vim.b[bufnr].diffview_index
  local bo = vim.bo[bufnr]
  if bo.modified then
    error('Diffview cannot reinterpret an edited index pane. Undo the edits first.', 0)
  end
  if bo.bomb or git_converts(file) then
    error('Diffview cannot override a UTF-8 BOM or Git working-tree-encoding.', 0)
  end
  local decoded = file.encoding == 'utf-8' and read_cp932(bufnr)
  -- Validate both panes before changing either one.
  if file.base then
    select_commit_cp932(file.base)
  else
    local problem = cp932_source_error(file, source_buffer(file))
    if problem then
      error(problem, 0)
    end
  end
  if decoded then
    reset_index(bufnr, -1, vim.split(decoded, '\n', { plain = true }))
  end
  file.encoding = 'cp932'
  file.explicit_cp932 = true
  pending[bufnr] = nil
  file.source, file.fenc = source_buffer(file)
  bo.fileencoding = file.encoding
  vim.b[bufnr].diffview_index = file
end

local function index_text(file)
  local bytes = git(file, 'cat-file', 'blob', ':0:' .. file.path)
  local text = bytes:gsub('^' .. BOM, ''):gsub('\r\n', '\n')
  if file.encoding == 'cp932' then
    text = decode_cp932(text)
  end
  return text
end

-- Both comparisons can edit one index buffer. For partial transfers,
-- track non-ASCII additions by source and count duplicates separately.
local function line_counts(text)
  local counts = {}
  for line in text:gmatch('[^\n]+') do
    if not is_ascii(line) then
      counts[line] = (counts[line] or 0) + 1
    end
  end
  return counts
end

local function take_lines(remaining, previous)
  local taken = {}
  local complete = true
  for line, count in pairs(previous) do
    local n = remaining[line]
    if not n or n < count then
      complete = false
    end
    if n then
      taken[line] = math.min(n, count)
      remaining[line] = n > count and n - count or nil
    end
  end
  -- Share intact hunks across undo entries instead of retaining copies.
  return complete and previous or taken
end

-- A new copy after undo can have exactly the same text as the abandoned
-- change. Inherit lines only from the current branch, up to the redo point.
local function previous_hunks(undo, changes)
  local previous
  for _, entry in ipairs(undo.entries) do
    if entry.curhead then
      break
    end
    previous = changes[entry.seq] or previous
  end
  return previous and previous.hunks or {}
end

---@return dotfiles.IndexTransfer
local function transfer_source(file, staged, undo, changes)
  local remaining = line_counts(staged)
  if not next(remaining) then
    return { hunks = {} }
  end
  -- A single undo block can include more than one programmatic edit.
  local digest = vim.fn.sha256(staged)
  local saved = changes[undo.seq_cur]
  if saved and saved.digest == digest then
    return saved
  end
  if file.encoding ~= 'ascii' then
    take_lines(remaining, line_counts(index_text(file)))
  end
  if not next(remaining) then
    -- Moving lines can complete a conversion without adding new text.
    local buf, encoding = source_buffer(file)
    return {
      base = file.base,
      digest = digest,
      conversion = buf
        and is_sjis(encoding) ~= is_sjis(file.encoding)
        and buffer_text(buf) == staged,
    }
  end

  local earlier = previous_hunks(undo, changes)
  if next(earlier) and not file.explicit_cp932 then
    -- A full copy replaces earlier hunks, even when some lines coincide.
    -- A visit without an edit must never claim the other pane's text.
    local buf, encoding = source_buffer(file)
    if
      buf
      and (encoding == '' or encoding == 'utf-8' or is_sjis(encoding))
      and buffer_text(buf) == staged
    then
      earlier = {}
    end
  end
  local hunks = {}
  for _, old in ipairs(earlier) do
    local lines = take_lines(remaining, old.lines)
    if next(lines) then
      table.insert(hunks, { base = old.base, fenc = old.fenc, lines = lines })
    end
  end
  if next(remaining) then
    table.insert(hunks, { base = file.base, fenc = file.fenc, lines = remaining })
  end
  return { digest = digest, hunks = hunks }
end

local function pending_transfer(bufnr, file, staged)
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local state = pending[bufnr]
  if state and state.tick == tick then
    return state.current
  end
  local undo = vim.fn.undotree(bufnr)
  local changes = state and state.changes or {}
  local current = transfer_source(file, staged or buffer_text(bufnr), undo, changes)
  changes[undo.seq_cur] = current
  pending[bufnr] = { tick = tick, current = current, changes = changes }
  return current
end

local function write_source(bufnr, file, staged, managed)
  local transfer = pending_transfer(bufnr, file, staged)
  if not transfer.hunks then
    local buf, encoding = source_buffer(file, transfer)
    local text
    if transfer.conversion and not managed then
      text = buf and buffer_text(buf)
      if text ~= staged then
        error('Diffview source changed. Check the source pane, undo and copy again.', 0)
      end
    end
    return buf, encoding, transfer.base, text
  end
  local source, fenc, base
  for _, hunk in ipairs(transfer.hunks) do
    local buf, encoding = source_buffer(file, hunk)
    if not buf then
      error('Diffview lost the original comparison. Undo the pending edits and copy again.', 0)
    end
    if file.explicit_cp932 then
      local problem = cp932_source_error(hunk, buf, encoding)
      if problem then
        error(problem .. ' Undo index edits and run :DiffviewIndexCP932 before copying again.', 0)
      end
    end
    -- Reloading a misread file does not repair text already copied. A real
    -- conversion can still be staged when the source contains those lines.
    if not managed and is_sjis(hunk.fenc) ~= is_sjis(encoding) then
      local current = line_counts(buffer_text(buf))
      for line, count in pairs(hunk.lines) do
        if (current[line] or 0) < count then
          error('Diffview source reading changed. Check the working pane, undo and copy again.', 0)
        end
      end
    end
    if
      source
      and not managed
      and not file.explicit_cp932
      and is_sjis(encoding) ~= is_sjis(fenc)
    then
      error(
        'Diffview cannot combine these hunks. Undo the last transfer and write them separately.',
        0
      )
    end
    source, fenc, base = buf, encoding, hunk.base
  end
  return source, fenc, base
end

local function check_conversion(bufnr, file, encoding, staged, source_text, reference)
  if is_ascii(staged) then
    return 'ascii'
  end
  -- Converting unchanged lines would stage edits outside the selected hunks.
  if file.encoding ~= 'ascii' and file.encoding ~= encoding and staged ~= source_text then
    if keeps_non_ascii(index_text(file), staged) then
      return file.encoding
    end
    local message = 'Diffview cannot convert a partial change.'
    local base = reference and vim.b[reference].diffview_decoded
    if
      not vim.bo[bufnr].bomb
      and base ~= 'utf-8-bom'
      and (file.encoding == 'utf-8' or base == 'utf-8')
    then
      message = message .. ' If both sides are CP932, undo pane edits and run :DiffviewIndexCP932.'
    end
    error(message .. ' For a full conversion, stage the whole file from the file panel.', 0)
  end
  if encoding == 'cp932' then
    local encoded = vim.iconv(staged, 'utf-8', 'cp932')
    if not encoded or vim.iconv(encoded, 'cp932', 'utf-8') ~= staged then
      error('Diffview cannot stage this text losslessly as CP932.', 0)
    end
  end
  return encoding
end

-- Remember the source reading even for non-ASCII indexes. Writes in the
-- same comparison normally need neither an index lookup nor a source scan.
local function set_encoding(bufnr, file, writing)
  local bo = vim.bo[bufnr]
  local staged = writing and bo.modified and buffer_text(bufnr) or nil
  local saved = file.encoding
  local encoding = file.explicit_cp932 and 'cp932' or saved
  local source, fenc = source_buffer(file)
  local reference = file.base
  local unchanged = file.source == (source or -1) and file.fenc == fenc
  if not bo.modified then
    pending[bufnr] = nil
    file.source, file.fenc = source or -1, fenc
  end
  if staged or (encoding == 'ascii' and (writing or not unchanged)) then
    -- Git attributes can change while the diff is open. Recheck on write.
    local managed = (file.explicit_cp932 or is_sjis(fenc) or pending[bufnr]) and git_converts(file)
    if file.explicit_cp932 and managed then
      error('Git working-tree-encoding changed. Reopen the diff before staging.', 0)
    end
    local text
    if staged and (pending[bufnr] or file.explicit_cp932 or not unchanged) then
      source, fenc, reference, text = write_source(bufnr, file, staged, managed)
    end
    local cp932 = saved == 'cp932'
    if managed then
      cp932 = false
    elseif file.explicit_cp932 or is_sjis(fenc) then
      cp932 = true
    elseif cp932 and (fenc == 'utf-8' or fenc == '') then
      text = text or buffer_text(source)
      cp932 = is_ascii(text)
    end
    encoding = cp932 and 'cp932' or 'utf-8'
    if staged then
      if source and saved ~= 'ascii' and saved ~= encoding then
        text = text or buffer_text(source)
        -- Retyping the original text sets 'modified' but stages no hunk.
        if not managed and text == staged and index_text(file):gsub('\n$', '') == staged then
          encoding = saved
        end
      end
      saved = check_conversion(bufnr, file, encoding, staged, text, reference)
      if saved ~= 'ascii' then
        encoding = saved
      end
    end
  end
  -- Neovim omits the BOM when writing CP932, even for an ASCII-only payload.
  if bo.bomb then
    if writing and saved == 'cp932' then
      error('Diffview cannot remove the UTF-8 BOM. Stage the whole file from the file panel.', 0)
    end
    encoding = 'utf-8'
  end
  if bo.fileencoding ~= encoding then
    bo.fileencoding = encoding
  end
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
  api.nvim_buf_attach(bufnr, false, {
    on_detach = function()
      pending[bufnr] = nil
    end,
  })
  api.nvim_buf_create_user_command(bufnr, 'DiffviewIndexCP932', function()
    try_selection(select_cp932, bufnr)
  end, { desc = 'Read ambiguous index bytes as CP932 before staging hunks' })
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
      file.source, file.fenc = source_buffer(file)
      pending[bufnr] = nil
      vim.b[bufnr].diffview_index = file
    end
    return result
  end
  guarded[adapter] = true
end

local function prepare_index(bufnr, ctx, view)
  local file = vim.b[bufnr].diffview_index
  local modified = vim.bo[bufnr].modified
  if modified and not file then
    return
  end
  local base = ctx.symbol == 'b' and vim.tbl_get(view, 'cur_layout', 'a', 'file', 'bufnr') or nil
  if file then
    if file.base ~= base then
      if modified then
        pending_transfer(bufnr, file)
      end
      file.base = base
      if file.explicit_cp932 and base then
        try_selection(select_commit_cp932, base)
      end
      if modified then
        file.source, file.fenc = source_buffer(file)
        vim.b[bufnr].diffview_index = file
      end
    end
    if not modified then
      set_encoding(bufnr, file, false)
    end
    return
  end
  local adapter = assert(view and view.adapter, 'Diffview Git adapter unavailable')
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
  if bo.buftype == '' then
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
      if not bo.modified then
        bo.modifiable = false
        bo.readonly = true
      end
      vim.notify(tostring(err), vim.log.levels.WARN)
    end
    return
  end

  -- Commit and merge panes are read-only. Never reinterpret a working buffer.
  if bo.modified or vim.b[bufnr].diffview_decoded then
    return
  end
  local encoding, text, exact = decode(buffer_text(bufnr))
  vim.b[bufnr].diffview_decoded = exact and encoding or 'unknown'
  if encoding == 'utf-8' and vim.startswith(text, BOM) then
    vim.b[bufnr].diffview_decoded = 'utf-8-bom'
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
  set_reference(bufnr, text, exact)
end

return M
