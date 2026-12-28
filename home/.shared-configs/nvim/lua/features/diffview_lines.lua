-- Diffview shares one editable index buffer between its staged and unstaged
-- comparisons. Once both may have contributed text, record where each new
-- line came from. Every undo entry keeps the state on both of its sides, so
-- undo and redo restore it instead of guessing from the text.
local api = vim.api

---@class dotfiles.IndexSource
---@field base? integer Commit pane, or nil for the working file
---@field fenc? string
---@field pane? integer Buffer that the comparison copies from
---@field tick? integer Version of that buffer when last read
---@field words? table<string, true> Its non-ASCII lines since the last switch

---@class dotfiles.IndexLine
---@field source dotfiles.IndexSource
---@field git? string Encoding of Git's own copy of the text
---@field order integer Higher for later additions
---@field was? {text: string, line?: dotfiles.IndexLine} The line before edits within it

---@class dotfiles.IndexState
---@field rows table<integer, dotfiles.IndexLine> Non-ASCII additions by zero-based row
---@field by dotfiles.IndexSource Comparison on screen during the last edit
---@field full? boolean The pane then matched that source without adding text
---@field old? boolean Its lines date from before the last write

---@class dotfiles.IndexLines
---@field buf integer
---@field known dotfiles.IndexSource[] The first one owns every line without an entry
---@field source dotfiles.IndexSource Comparison on screen
---@field shown integer Version of the index buffer when it appeared
---@field text? string[] Copy of the index text, present only while tracking
---@field cut table<string, {source: dotfiles.IndexSource, git?: string}> Lines removed in this comparison
---@field git table<string, integer> Non-ASCII lines in Git's index
---@field encoding? string Encoding of Git's index
---@field had table<string, string> Encoding in which Git last had each non-ASCII line
---@field saved integer Undo number at the last write
---@field shared table<string, true> Lines that both Git and the first comparison supplied
---@field state dotfiles.IndexState
---@field floor integer Last undo number before tracking began
---@field edits table<integer, {before: dotfiles.IndexState, after: dotfiles.IndexState, undone?: boolean}>
---@field order integer
---@field bytes? integer[] Row, column and extent of the last byte change
---@field inserted? {seq: integer, first: integer, text: string[], moving: boolean}
---@field replayed? table Undo tree while undo or redo is in progress
local Lines = {}
Lines.__index = Lines

local function is_ascii(text)
  return not text:find('[\128-\255]')
end

function Lines.new(buf)
  local self = setmetatable({ buf = buf, had = {}, saved = -1 }, Lines)
  self:reset({})
  return self
end

---@param source dotfiles.IndexSource
function Lines:reset(source, pane)
  self.known, self.state, self.edits = { source }, { rows = {}, by = source }, {}
  self.floor, self.order, self.git, self.shared = 0, 0, {}, {}
  self.text, self.inserted, self.bytes, self.replayed = nil, nil, nil, nil
  self:watch(source, pane)
end

function Lines:watch(source, pane)
  self.source, self.cut = source, {}
  self.shown = api.nvim_buf_get_changedtick(self.buf)
  source.pane, source.tick, source.words = pane, nil, {}
  if self.text then
    Lines.supplies(source, '')
  end
end

-- The pane can change or close after a line was copied from it.
---@param source dotfiles.IndexSource
---@return boolean? Whether the comparison has shown this text
function Lines.supplies(source, text)
  local pane = source.pane
  if pane and api.nvim_buf_is_loaded(pane) then
    local tick = api.nvim_buf_get_changedtick(pane)
    if tick ~= source.tick then
      source.tick = tick
      for _, line in ipairs(api.nvim_buf_get_lines(pane, 0, -1, false)) do
        if not is_ascii(line) then
          source.words[line] = true
        end
      end
    end
  end
  return source.words[text]
end

function Lines:edited()
  return self.shown ~= api.nvim_buf_get_changedtick(self.buf)
end

-- Until a second comparison appears, all pending lines share one source.
-- Edits then need no bookkeeping, however long the undo history is.
function Lines:show(base, fenc, pane)
  local source
  for _, known in ipairs(self.known) do
    if known.base == base and known.fenc == fenc then
      source = known
    end
  end
  if not source then
    source = { base = base, fenc = fenc }
    if not self.text then
      local undo = vim.fn.undotree(self.buf)
      if not vim.bo[self.buf].modified and not next(undo.entries) then
        return self:reset(source, pane)
      end
      self.floor = undo.seq_last
      self.text = api.nvim_buf_get_lines(self.buf, 0, -1, false)
      if not vim.bo[self.buf].modified then
        self:staged(self.text)
      end
      self:find_shared()
    end
    table.insert(self.known, source)
  end
  self:watch(source, pane)
end

-- Before tracking began, a copy of a line that Git also has cannot be told
-- apart from it. Do not take a duplicate of either one for Git's own text.
function Lines:find_shared()
  local counts = {}
  for _, line in ipairs(next(self.git) and self.text or {}) do
    if self.git[line] then
      counts[line] = (counts[line] or 0) + 1
      if counts[line] > self.git[line] and Lines.supplies(self.known[1], line) then
        self.shared[line] = true
      end
    end
  end
end

-- Every line on screen is now Git's own.
---@param seq? integer Undo number, or nil if nothing had changed
---@param encoding string Encoding just staged
---@param keeps fun(source: dotfiles.IndexSource): boolean Whether the source has that encoding
function Lines:written(seq, encoding, keeps)
  self.saved = seq or self.saved
  self:staged(self.text or api.nvim_buf_get_lines(self.buf, 0, -1, false), encoding)
  if self.text then
    for _, edit in pairs(self.edits) do
      edit.before.old, edit.after.old = true, true
    end
    self.shared = {}
    local state = { rows = {}, by = self.state.by }
    for row, line in pairs(self.state.rows) do
      if keeps(line.source) then
        state.rows[row] = { source = line.source, order = line.order, git = encoding }
      end
    end
    for _, entry in ipairs(vim.fn.undotree(self.buf).entries) do
      local edit = self.edits[entry.seq]
      if entry.curhead then
        -- With 'undolevels' at 0, u can also have redone this entry.
        if edit then
          edit[edit.undone == false and 'after' or 'before'] = state
        end
        break
      elseif edit then
        edit.after = edit.after == self.state and state or edit.after
      end
    end
    self.state = state
  end
end

---@param text string[] The lines in Git's index
---@param encoding? string Nil if it has not changed
function Lines:staged(text, encoding)
  self.git, self.encoding = {}, encoding or self.encoding
  for _, line in ipairs(text) do
    if not is_ascii(line) then
      self.git[line] = (self.git[line] or 0) + 1
      self.had[line] = self.encoding
    end
  end
end

-- A line cut or copied within the index arrives as new text. It keeps its
-- former source if the comparison on screen never contained it.
---@param rows table<integer, dotfiles.IndexLine> Rows of the text already updated
---@param first integer
---@param last integer End of the new lines
function Lines:origin(text, rows, first, last)
  if Lines.supplies(self.source, text) then
    return { source = self.source }
  end
  if self.cut[text] then
    return self.cut[text]
  end
  -- Copies of the same text can differ. :copy and p usually put a new one
  -- next to the line it came from.
  local nearest, distance
  for i, line in ipairs(self.text) do
    if line == text and (i <= first or i > last) then
      local gap = i <= first and first - i or i - last - 1
      if not distance or gap < distance then
        nearest, distance = i, gap
      end
    end
  end
  return nearest and self:owner(rows[nearest - 1], text) or { source = self.source }
end

-- Lines without an entry were in Git or came from the first comparison.
-- A pending line can have the same text as one of Git's own.
function Lines:owner(line, text)
  if line then
    return line
  end
  if self.git[text] and not self.shared[text] then
    return { source = self.source, git = self.encoding }
  end
  return self:unrecorded(text)
end

---@return string[] removed
local function splice(text, first, last, added)
  local removed, count = vim.list_slice(text, first + 1, last), #text
  local shift = #added - (last - first)
  if shift > 0 then
    for i = count, last + 1, -1 do
      text[i + shift] = text[i]
    end
  elseif shift < 0 then
    for i = last + 1, count - shift do
      text[i + shift] = text[i]
    end
  end
  for i, line in ipairs(added) do
    text[first + i] = line
  end
  -- Neovim reports an emptied buffer as having no lines at all.
  text[1] = text[1] or ''
  return removed
end

-- Typing a line back after a slip returns it to its former source.
---@param new fun(text: string): dotfiles.IndexLine
function Lines:edit_within(old, before, text, new)
  local was = old and old.was
  if not is_ascii(before) and not (old and old.source == self.source) then
    was = { text = before, line = old }
  end
  local former = was
  while former and former.text ~= text do
    former = former.line and former.line.was
  end
  if former then
    return former.line
  end
  local line = new(text)
  line.was = was
  return line
end

-- :sort reports one replacement with the same lines in another order.
local function reordered(removed, added)
  local before, after = vim.list_slice(removed), vim.list_slice(added)
  table.sort(before)
  table.sort(after)
  return vim.deep_equal(before, after)
end

-- Pair lines with equal text, preferring the same position. One command
-- that sorts, joins or filters lines does not change where they came from.
local function pair_equal(removed, added)
  local pairs_, unused = {}, {}
  for i, text in ipairs(removed) do
    if added[i] == text then
      pairs_[i] = i
    elseif not is_ascii(text) then
      unused[text] = unused[text] or {}
      table.insert(unused[text], i)
    end
  end
  for i, text in ipairs(added) do
    if not pairs_[i] and unused[text] then
      pairs_[i] = table.remove(unused[text], 1)
    end
  end
  return pairs_
end

---@param whole boolean Complete lines were replaced, not characters within them
function Lines:replace(rows, first, removed, added, whole)
  local old = self.state.rows
  -- A replacement that brings other lines along is a copy of all of them.
  local copied = whole and not reordered(removed, added)
  local equal, kept = copied and {} or pair_equal(removed, added), {}
  for _, i in pairs(equal) do
    kept[i] = true
  end
  for i, text in ipairs(removed) do
    if not kept[i] and not is_ascii(text) then
      self.cut[text] = self:owner(old[first + i - 1], text)
    end
  end
  local function origin(text)
    local from = self:origin(text, rows, first, first + #added)
    return { source = from.source, git = from.git, order = self.order }
  end
  for i, text in ipairs(added) do
    local row = first + i - 1
    if equal[i] then
      rows[row] = old[first + equal[i] - 1]
    elseif not is_ascii(text) then
      if whole or not removed[i] or kept[i] then
        rows[row] = origin(text)
      else
        rows[row] = self:edit_within(old[row], removed[i], text, origin)
      end
    end
  end
end

-- A deletion can finish a command that inserted the new lines first.
function Lines:finish_insert(inserted, rows, first, removed)
  local old = self.state.rows
  local target = inserted.first - (first < inserted.first and #removed or 0)
  for i, j in pairs(pair_equal(removed, inserted.text)) do
    rows[target + i - 1] = old[first + j - 1]
  end
end

-- Called for every line event. Undo and redo replay a synced block. Their
-- state is restored afterwards, so only the copy of the text must follow.
function Lines:changed(first, last, new_last)
  local bytes, inserted = self.bytes, self.inserted
  self.bytes = nil
  if not self.text then
    self.state, self.edits = { rows = {}, by = self.source }, {}
    return
  end
  local added = api.nvim_buf_get_lines(self.buf, first, new_last, false)
  local removed = splice(self.text, first, last, added)
  local undo = self.replayed or vim.fn.undotree(self.buf)
  if undo.synced ~= 0 then
    self.replayed, self.inserted = undo, nil
    return
  end
  local rows, shift = {}, new_last - last
  local same = true
  for row, line in pairs(self.state.rows) do
    if row < first then
      rows[row] = line
    elseif row >= last then
      rows[row + shift] = line
      same = same and shift == 0
    else
      same = false
    end
  end
  -- Undo must also find the state from before a line of Git's was removed.
  for _, line in ipairs(vim.list_extend(vim.list_slice(removed), added)) do
    same = same and is_ascii(line)
  end
  self.order = self.order + 1
  -- Some commands report bytes after the lines. A leftover never has the
  -- same extent as the next change of complete lines.
  local whole = vim.deep_equal(bytes, { first, 0, last - first, 0, #added, 0 })
  self:replace(rows, first, removed, added, whole)
  local seq = undo.seq_cur
  if #added == 0 and inserted and inserted.seq == seq then
    -- :move inserts the lines without reporting bytes. A filter inserts its
    -- output below the lines it then deletes. Without undo entries, that
    -- looks the same as two separate edits.
    local filtered = last == inserted.first and next(undo.entries) ~= nil
    if filtered or (inserted.moving and vim.deep_equal(inserted.text, removed)) then
      self:finish_insert(inserted, rows, first, removed)
      same = false
    end
  end
  self.inserted = last == first and { seq = seq, first = first, text = added, moving = not whole }
    or nil
  -- Edits elsewhere share one table, whatever the size of the pending text.
  if not same or self.state.by ~= self.source or self.state.full then
    self:record(seq, {
      rows = same and self.state.rows or rows,
      by = self.source,
      old = self.state.old,
    })
  end
end

function Lines:record(seq, state)
  self.edits[seq] = self.edits[seq] or { before = self.state }
  self.edits[seq].after = state
  self.state = state
end

-- An entry without a record did not affect any tracked line. Before the
-- second comparison appeared, no line needed one. With 'undolevels' at 0,
-- u also redoes, so follow each entry instead of its position in the tree.
function Lines:navigated()
  local undo = self.replayed
  self.bytes, self.inserted, self.replayed = nil, nil, nil
  if not undo then
    return
  end
  local reached = 0
  for _, entry in ipairs(undo.entries) do
    if entry.curhead then
      local edit = self.edits[entry.seq]
      if edit then
        edit.undone = not edit.undone
        self.state = edit.undone and edit.before or edit.after
      elseif entry.seq <= self.floor then
        -- The tree still has the position from before the undo or redo.
        reached = undo.seq_cur == entry.seq and reached or entry.seq
        self.state = { rows = {}, by = self.known[1], old = reached <= self.saved }
        self:find_shared()
      end
      return
    end
    reached = entry.seq
  end
end

-- The last edit completed a match with the comparison on screen. Undo still
-- returns to the sources from before that edit.
---@param positions? table<integer, string> Nil if the change added no text
function Lines:convert(positions)
  local state = {
    rows = self.state.rows,
    by = self.source,
    full = not positions,
    old = self.state.old,
  }
  if positions then
    state.rows = {}
    for row in pairs(positions) do
      state.rows[row] = { source = self.source, order = self.order }
    end
  end
  local undo, seq = vim.fn.undotree(self.buf), nil
  for _, entry in ipairs(undo.entries) do
    local edit = self.edits[entry.seq]
    -- With 'undolevels' at 0, u can also have redone this entry.
    if entry.curhead and not (edit and edit.undone == false) then
      -- Redo leads out of this state. It must not carry a match along.
      if edit then
        edit.before = state
      else
        self.edits[entry.seq] = { before = state, after = self.state, undone = true }
      end
      break
    end
    seq = entry.seq
  end
  self:record(seq or undo.seq_cur, state)
end

-- Undo can restore a line that a write removed from Git. It counts as new
-- text from the comparison on screen, unless the index has its old encoding.
function Lines:unrecorded(text)
  if self.state.old and self.had[text] and not self.git[text] then
    return { source = self.source, order = 0, git = self.had[text] }
  end
  -- The first comparison cannot have supplied text that it never contained.
  local git = self.git[text] and not Lines.supplies(self.known[1], text)
  return { source = self.known[1], order = 0, git = git and self.encoding or nil }
end

-- Count duplicates rather than guessing which copy Git already has. The
-- latest additions are the pending ones.
---@param positions table<integer, string> Non-ASCII lines by zero-based row
---@param remaining table<string, integer> Occurrences beyond those in Git
---@param follow boolean Whether copies of Git's own lines can keep the index encoding
---@return table<dotfiles.IndexSource, table<string, integer>> sources
---@return dotfiles.IndexSource? latest The source of the most recent addition
function Lines:pending(positions, remaining, follow)
  local found, sources = {}, {}
  local latest
  for row, text in pairs(positions) do
    if remaining[text] then
      found[text] = found[text] or {}
      table.insert(found[text], self.state.rows[row] or self:unrecorded(text))
    end
  end
  for text, lines in pairs(found) do
    table.sort(lines, function(a, b)
      return a.order > b.order
    end)
    for i = 1, remaining[text] do
      local line = lines[i]
      if not (follow and line.git == self.encoding) then
        local counts = sources[line.source] or {}
        counts[text] = (counts[text] or 0) + 1
        sources[line.source] = counts
        if
          not latest
          or line.order > latest.order
          or (line.order == latest.order and line.source == self.source)
        then
          latest = line
        end
      end
    end
  end
  return sources, latest and latest.source
end

---@param reachable table<integer, boolean>
function Lines:prune(reachable)
  for seq in pairs(self.edits) do
    if not reachable[seq] then
      self.edits[seq] = nil
    end
  end
end

return Lines
