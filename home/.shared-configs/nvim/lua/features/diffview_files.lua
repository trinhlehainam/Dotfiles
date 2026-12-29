-- Diffview supplies lines, but staging writes bytes. Keep index-only metadata
-- on the virtual buffer and leave the user's working buffer untouched.
local api = vim.api
local Lines = require('features.diffview_lines')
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

-- Keep undo history in Lua. Storing it in vim.b would copy it between Lua
-- and Vimscript every time a window is entered.
---@class dotfiles.IndexVersion
---@field digest string
---@field encoding string

---@class dotfiles.IndexHistory
---@field replacements table<integer, boolean> Whole-buffer replacements by undo number
---@field replacement_tick? integer Whole replacement with undo disabled
---@field written table<integer, dotfiles.IndexVersion> Previously staged versions
---@field parents {last: integer, version?: dotfiles.IndexVersion}[] Index versions by undo range
---@field index? dotfiles.IndexVersion Current non-ASCII index
---@field from_seq? integer Undo number before the last undo or redo
---@field lines dotfiles.IndexLines

---@type table<integer, dotfiles.IndexHistory>
local histories = {}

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
local function shows_file(buf, path)
  if not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= '' then
    return false
  end
  local name = api.nvim_buf_get_name(buf)
  if name == path or vim.fs.normalize(name, { expand_env = false }) == path then
    return true
  end
  local real = vim.uv.fs_realpath(path)
  return real ~= nil and vim.uv.fs_realpath(name) == real
end

-- bufnr() resolves file identity (including symlinks) but reads a name like
-- [1].txt as a pattern. Check the other buffers only if it found another file.
local function working_buffer(file)
  local path = vim.fs.joinpath(file.toplevel, file.path)
  local found = vim.fn.bufnr(path)
  if found < 1 then
    return
  elseif shows_file(found, path) then
    return found
  end
  return vim.iter(api.nvim_list_bufs()):find(function(buf)
    return shows_file(buf, path)
  end)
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

-- Undo can bring back a non-ASCII line after a write left only ASCII in Git.
-- Check the text too. Undo number zero can refer to a different version after
-- pruning, and multiple programmatic changes can share one undo number.
local function staged_version(encoding, text, digest)
  if encoding ~= 'ascii' then
    return { encoding = encoding, digest = digest or vim.fn.sha256(text) }
  end
end

-- Two branches can start with identical text but different index bytes.
-- Undo numbers increase even on a new branch. Store the version replaced
-- by each range of edits once, without copying it into every undo entry.
local function remember_parents(history, newest)
  local groups = history.parents
  local previous = groups[#groups]
  if previous and previous.version == history.index then
    previous.last = math.max(previous.last, newest)
  elseif not previous or newest > previous.last then
    groups[#groups + 1] = { last = newest, version = history.index }
  end
end

local function parent_version(groups, seq)
  for i = #groups, 1, -1 do
    if i == 1 or groups[i - 1].last < seq then
      return groups[i].version
    end
  end
end

local function change_number(bufnr)
  if api.nvim_get_current_buf() == bufnr then
    return vim.fn.changenr()
  end
  return vim.fn.undotree(bufnr).seq_cur
end

local function watch_index(bufnr, initial)
  ---@type dotfiles.IndexHistory
  local history = {
    lines = Lines.new(bufnr),
    replacements = {},
    written = { [0] = initial },
    index = initial,
    parents = {},
  }
  histories[bufnr] = history
  api.nvim_buf_attach(bufnr, false, {
    on_bytes = function(_, _, _, row, col, _, old_rows, old_col, _, new_rows, new_col)
      history.lines.bytes = { row, col, old_rows, old_col, new_rows, new_col }
    end,
    on_lines = function(_, buf, tick, first, old_end, new_end)
      history.from_seq = nil
      history.lines:changed(first, old_end, new_end)
      -- :%diffget touches only differing ranges. A real replacement also
      -- copies the matching lines. No other lines are at risk in a one-line file.
      if
        first ~= 0
        or (old_end == 1 and new_end == 1)
        or new_end ~= api.nvim_buf_line_count(buf)
      then
        return
      end
      -- Undo and redo replay a synced block. Reuse the original decision.
      local undo = vim.fn.undotree(buf)
      if undo.synced == 0 then
        if next(undo.entries) then
          history.replacements[undo.seq_cur] = true
        else
          history.replacement_tick = tick
        end
      end
    end,
    on_changedtick = function(_, buf)
      -- A single comparison needs only the undo number. Walking the tree
      -- on every step of :undo 0 would make a long undo quadratic.
      history.from_seq = change_number(buf)
      remember_parents(history, history.from_seq)
      history.lines:navigated()
    end,
    on_detach = function()
      histories[bufnr] = nil
    end,
  })
end

-- :edit and :bunload leave an empty pane that Diffview does not fill again.
local function require_history(bufnr)
  if not histories[bufnr] then
    error('Diffview index pane was reloaded. Run :bwipeout! in it, then select the file again.', 0)
  end
end

-- Forget versions that neither undo nor redo can reach any more.
local function prune_history(bufnr)
  local history = histories[bufnr]
  local undo = vim.fn.undotree(bufnr)
  local reachable, oldest = {}, undo.seq_last
  local function visit(entries)
    for _, entry in ipairs(entries) do
      reachable[entry.seq] = true
      oldest = math.min(oldest, entry.seq)
      visit(entry.alt or {})
    end
  end
  visit(undo.entries)
  history.lines:prune(reachable)
  for seq in pairs(history.replacements) do
    if not reachable[seq] then
      history.replacements[seq] = nil
    end
  end
  for seq in pairs(history.written) do
    if seq ~= 0 and not reachable[seq] then
      history.written[seq] = nil
    end
  end
  history.parents = vim.tbl_filter(function(group)
    return group.last >= oldest
  end, history.parents)
end

-- With undo disabled, every edit has the same undo number. A replacement
-- then belongs only to the buffer version that received it.
local function whole_replacement(history, seq, tick)
  return history.replacements[seq] or history.replacement_tick == tick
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

-- Compare the non-ASCII lines and the gaps between them. An insertion
-- or deletion in an ASCII hunk can shift later lines. A move can shorten
-- the gap on one side of a Japanese line and lengthen it on the other.
local function ascii_edit(original, staged)
  local function lines(text)
    local next_line = (text .. '\n'):gmatch('([^\n]*)\n')
    return function()
      local gap = 0
      local line = next_line()
      while line and is_ascii(line) do
        gap = gap + 1
        line = next_line()
      end
      return line, gap
    end
  end
  local before, after = lines(original), lines(staged)
  local added, removed
  while true do
    local old, old_gap = before()
    local new, new_gap = after()
    added = added or new_gap > old_gap
    removed = removed or new_gap < old_gap
    if old ~= new or (added and removed) then
      return false
    end
    if not old then
      return true
    end
  end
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
  require_history(bufnr)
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
  -- Undo must not bring back text from the earlier reading.
  local text = vim.split(decoded or buffer_text(bufnr), '\n', { plain = true })
  reset_index(bufnr, -1, text)
  file.encoding = 'cp932'
  file.explicit_cp932 = true
  file.source, file.fenc = source_buffer(file)
  histories[bufnr].lines:staged(text, file.encoding)
  histories[bufnr].lines:show(file.base, file.fenc, file.source)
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
local function line_counts(text, positions)
  local counts, row = {}, 0
  for line in (text .. '\n'):gmatch('([^\n]*)\n') do
    if not is_ascii(line) then
      counts[line] = (counts[line] or 0) + 1
      if positions then
        positions[row] = line
      end
    end
    row = row + 1
  end
  return counts
end

-- Typing beside an ASCII-only pane keeps a CP932 index in CP932. If a
-- transfer came from that pane before it lost its non-ASCII text, its
-- current contents cannot establish how the original should be read.
local function source_encoding(file, buf, encoding, copied)
  if file.encoding == 'cp932' and not is_sjis(encoding) and is_ascii(buffer_text(buf)) then
    if copied then
      error('Diffview source changed. Check the source pane, undo and copy again.', 0)
    end
    return 'cp932'
  end
  return encoding
end

-- Use the encoding that a write from this source would produce. Git's
-- copy has no pane, so it cannot prove a complete conversion.
local function sorted_source(file, origin, info, managed)
  if type(origin) == 'string' then
    return nil, managed and 'utf-8' or origin
  end
  local buf, encoding = source_buffer(file, origin)
  if managed then
    return buf, 'utf-8'
  end
  if buf and is_sjis(encoding) == is_sjis(origin.fenc) then
    return buf, source_encoding(file, buf, encoding, info.copied)
  end
end

-- Any of the identical copies could survive. All must agree on the staged
-- encoding. To change it, each possible last supplier must match the file.
---@param possible dotfiles.IndexCandidates
local function sort_settled(file, possible, staged, managed)
  if managed and file.encoding ~= 'cp932' then
    return true
  end
  local cp932
  for origin, info in pairs(possible.origins) do
    local buf, encoding = sorted_source(file, origin, info, managed)
    if not encoding or (cp932 ~= nil and cp932 ~= is_sjis(encoding)) then
      return false
    end
    cp932 = is_sjis(encoding)
    if
      info.last >= possible.last
      and file.encoding ~= 'ascii'
      and cp932 ~= is_sjis(file.encoding)
      and (not buf or buffer_text(buf) ~= staged)
    then
      return false
    end
  end
  return true
end

-- Match the pending non-ASCII lines to the comparisons they came from.
---@return table<dotfiles.IndexSource, dotfiles.IndexHunk>? sources Nil if no text was added
---@return dotfiles.IndexSource? latest Comparison behind the latest addition, or else the last edit
---@return boolean? converted Whether that edit matched the whole source without adding text
---@return dotfiles.IndexCandidates? possible Sources a sort could have exchanged
local function pending_sources(bufnr, file, staged)
  local lines = histories[bufnr].lines
  local positions = {}
  local remaining = line_counts(staged, positions)
  if file.encoding ~= 'ascii' then
    local staged_lines = vim.split(index_text(file), '\n', { plain = true })
    lines:staged(staged_lines, file.encoding)
    for _, line in ipairs(staged_lines) do
      local count = remaining[line]
      if count then
        remaining[line] = count > 1 and count - 1 or nil
      end
    end
  end
  if not next(positions) then
    return {}
  end
  -- Only an edit can complete a match. Visiting a similar pane cannot.
  local pane, encoding = source_buffer(file)
  local matches = pane and lines.state.by == lines.source and buffer_text(pane) == staged
  if not next(remaining) then
    -- Moving lines can complete a conversion without adding new text.
    if matches and not lines.state.full and is_sjis(encoding) ~= is_sjis(file.encoding) then
      lines:convert()
    end
    return nil, lines.state.by, lines.state.full
  end
  local follow = file.encoding ~= 'ascii'
  local sources, latest, possible = lines:pending(positions, remaining, follow)
  -- A match can settle a transfer only when the matching pane must have
  -- supplied the last pending text. Earlier hunks and moves do not count.
  local fresh = latest == lines.source
  if possible then
    for origin, info in pairs(possible.origins) do
      if origin ~= lines.source and info.last >= possible.last then
        fresh = false
      end
    end
  end
  local carried = possible ~= nil
  for source in pairs(sources) do
    carried = carried or source ~= lines.source
  end
  -- An ASCII hunk can complete a match without touching the lines copied
  -- earlier. A match alone cannot change their encoding.
  local keeps_encoding = file.encoding ~= 'ascii'
    and is_sjis(encoding) == is_sjis(file.encoding)
    and not (possible and possible.origins[file.encoding])
  if
    matches
    and carried
    and not file.explicit_cp932
    and (fresh or keeps_encoding)
    and (encoding == '' or encoding == 'utf-8' or is_sjis(encoding))
  then
    lines:convert(positions)
    sources, latest, possible = lines:pending(positions, remaining, follow)
  end
  return sources, latest, nil, possible
end

---@param hunk dotfiles.IndexSource
---@param additions dotfiles.IndexHunk
---@return integer? buf
---@return string? encoding
local function check_source(file, hunk, additions, managed)
  local buf, encoding = source_buffer(file, hunk)
  if not buf then
    -- There was no working pane when this text was typed. A pane that
    -- disappeared after a transfer still has to be checked.
    if not hunk.base and not hunk.pane and not hunk.fenc and not file.explicit_cp932 then
      return nil, file.encoding
    end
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
    for line, count in pairs(additions.counts) do
      if (current[line] or 0) < count then
        error('Diffview source reading changed. Check the working pane, undo and copy again.', 0)
      end
    end
  end
  if not managed then
    encoding = source_encoding(file, buf, encoding, additions.copied)
  end
  return buf, encoding
end

local function write_source(bufnr, file, staged, managed)
  if not vim.bo[bufnr].modified then
    error('Diffview has no pending changes. Check the index before retrying.', 0)
  end
  local sources, latest, converted, possible = pending_sources(bufnr, file, staged)
  if possible and not sort_settled(file, possible, staged, managed) then
    error(
      'Diffview cannot tell identical lines apart after a sort. Undo the sort and remove'
        .. ' the unwanted copy first, or delete all copies and copy from the intended pane.',
      0
    )
  end
  if not sources then
    latest = assert(latest)
    local buf, encoding = source_buffer(file, latest)
    local text
    if not managed then
      text = buf and buffer_text(buf)
      if text ~= staged and converted then
        error('Diffview source changed. Check the source pane, undo and copy again.', 0)
      elseif text ~= staged then
        return -- Moved lines keep their encoding without a full match.
      end
    end
    return buf, encoding, latest.base, text
  end
  if not latest then
    return
  end
  -- Several comparisons can agree on the encoding. Only the one that supplied
  -- the latest text can prove that the pane is a complete copy.
  local source, fenc = check_source(file, latest, sources[latest], managed)
  sources[latest] = nil
  for hunk, lines in pairs(sources) do
    local _, encoding = check_source(file, hunk, lines, managed)
    if not managed and not file.explicit_cp932 and is_sjis(encoding) ~= is_sjis(fenc) then
      error(
        'Diffview cannot combine these hunks. Keep only the first hunk to stage it.'
          .. ' To stage both, save the file in one encoding and stage it from the file panel.',
        0
      )
    end
  end
  return source, fenc, latest.base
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

-- Typing the original text back can leave 'modified' set. A conversion
-- needs more evidence than a matching source and an ASCII-only hunk.
local function keep_index_encoding(file, staged, replaced)
  local original = index_text(file):gsub('\n$', '')
  if original == staged then
    return true
  end
  if replaced then
    return false
  end
  return ascii_edit(original, staged)
end

-- An undo can restore a version different from the one first written at
-- its destination. Redo uses the original destination. Check the text in
-- both cases because undo numbers alone do not uniquely identify it.
local function previous_version(history, seq, staged)
  local from = history.from_seq
  local parent = from and seq <= from and parent_version(history.parents, from)
  local written = history.written[seq]
  if not (parent or written) then
    return
  end
  local digest = vim.fn.sha256(staged)
  if parent and parent.digest == digest then
    return parent, digest
  end
  if written and written.digest == digest then
    return written, digest
  end
  return nil, digest
end

-- A normal write within one comparison needs no undo walk or index lookup.
-- Remember the original reading in case the source later changes.
local function set_encoding(bufnr, file, writing)
  local bo = vim.bo[bufnr]
  local staged = writing and bo.modified and buffer_text(bufnr) or nil
  local saved = file.encoding
  local encoding = file.explicit_cp932 and 'cp932' or saved
  local source, fenc = source_buffer(file)
  local reference = file.base
  local unchanged = file.source == (source or -1) and file.fenc == fenc
  local history = histories[bufnr]
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local seq = staged and change_number(bufnr)
  local prior, digest
  if staged and not file.explicit_cp932 then
    prior, digest = previous_version(history, seq, staged)
  end
  local differs = source and saved ~= 'ascii' and is_sjis(fenc) ~= (saved == 'cp932')
  if not bo.modified then
    file.source, file.fenc = source or -1, fenc
    history.lines:show(file.base, fenc, source)
    if differs then
      history.lines:track()
    end
  end
  local needs_encoding = staged or (encoding == 'ascii' and (writing or not unchanged))
  -- Git attributes can change while the diff is open, even before an undo.
  local may_use_cp932 = file.explicit_cp932
    or saved == 'cp932'
    or (prior and prior.encoding == 'cp932')
    or is_sjis(fenc)
    or history.lines.text
  local managed = needs_encoding and may_use_cp932 and git_converts(file)
  -- If Git now requires UTF-8 for a raw CP932 index, apply the same
  -- whole-file check to a restored version as to a fresh edit.
  if prior and not (managed and saved == 'cp932') then
    -- Two saved versions can have identical text in different encodings.
    -- Restore the old encoding only when undo also restores different text.
    if not history.index or digest ~= history.index.digest then
      saved = managed and 'utf-8' or prior.encoding
    end
    encoding = saved
  elseif needs_encoding then
    if file.explicit_cp932 and managed then
      error('Git working-tree-encoding changed. Reopen the diff before staging.', 0)
    end
    local text
    -- A different encoding beside the index needs proof of each line's source.
    if staged and (#history.lines.known > 1 or file.explicit_cp932 or differs or not unchanged) then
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
        local replaced = whole_replacement(history, seq, tick)
        if not managed and text == staged and keep_index_encoding(file, staged, replaced) then
          encoding = saved
        end
      end
      saved = check_conversion(bufnr, file, encoding, staged, text, reference)
      -- A partial change can keep the old bytes only while Git permits them.
      if managed and saved == 'cp932' then
        error(
          'Git working-tree-encoding requires a UTF-8 index. Stage the whole file from the file panel.',
          0
        )
      end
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
  if seq and not file.explicit_cp932 then
    return saved, seq, staged_version(saved, staged, digest)
  end
  return saved, seq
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
  if encoding ~= 'ascii' then
    if dos then
      text = text:gsub('\r\n', '\n')
    end
    if bo.endofline then
      text = text:sub(1, -2)
    end
  end
  if encoding == 'cp932' then
    reset_index(bufnr, -1, vim.split(text, '\n', { plain = true }))
  else
    local first = api.nvim_buf_get_lines(bufnr, 0, 1, false)
    if bo.bomb then
      first[1] = first[1]:gsub('^' .. BOM, '')
    end
    reset_index(bufnr, 1, first)
  end
  assert(exact, 'Diffview cannot round-trip the original CP932 bytes. Staging is disabled.')
  watch_index(bufnr, staged_version(encoding, text))
  if encoding ~= 'ascii' then
    histories[bufnr].lines:staged(vim.split(text, '\n', { plain = true }), encoding)
  end
  set_encoding(bufnr, file, false)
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
    require_history(bufnr)
    local encoding, seq, version = set_encoding(bufnr, file, true)
    local result = stage(writer, entry)
    local history = histories[bufnr]
    if history and not vim.bo[bufnr].modified then
      file.encoding = encoding
      if seq then
        remember_parents(history, seq)
        -- A write after undo can keep different bytes for identical text.
        -- Leave the original version available for redo.
        local old = history.written[seq]
        if not old or not version or old.digest ~= version.digest then
          history.written[seq] = version
        end
        history.index = version
        if history.lines.text then
          prune_history(bufnr)
        end
      end
      local source, fenc = source_buffer(file)
      file.source, file.fenc = source or -1, fenc
      history.lines:written(seq, encoding, function(line_source)
        return is_sjis(line_source.fenc) == (encoding == 'cp932')
      end)
      history.lines:show(file.base, fenc, source)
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
    require_history(bufnr)
    if file.base ~= base then
      if modified and histories[bufnr].lines:edited() then
        -- Check for a full match while the comparison that made it is known.
        pending_sources(bufnr, file, buffer_text(bufnr))
        prune_history(bufnr)
      end
      file.base = base
      if file.explicit_cp932 and base then
        try_selection(select_commit_cp932, base)
      end
      if modified then
        file.source, file.fenc = source_buffer(file)
        histories[bufnr].lines:show(base, file.fenc, file.source)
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
    if ctx and ctx.rev and (ctx.rev.stage or 0) > 0 then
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
