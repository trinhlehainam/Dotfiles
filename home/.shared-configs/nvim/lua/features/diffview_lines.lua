-- Diffview shares one editable index buffer between its staged and unstaged
-- comparisons. Track new lines once two panes can contribute text or the
-- index and its source have different encodings. Store both sides of each
-- relevant undo entry so undo and redo can restore the line sources.
local api = vim.api

---@class dotfiles.IndexSource
---@field base? integer Commit pane, or nil for the working file
---@field fenc? string
---@field pane? integer Buffer that the comparison copies from
---@field tick? integer Version of that buffer when last read
---@field words table<string, integer> Last tick each non-ASCII line was seen on this visit
---@field changed? boolean The pane changed during this visit

---@class dotfiles.IndexOrigin
---@field last integer Latest possible transfer from this pane
---@field copied? boolean A line may have been copied from the pane

---@alias dotfiles.IndexOrigins table<dotfiles.IndexSource|string, dotfiles.IndexOrigin> Pane or Git encoding

---@class dotfiles.IndexGroup
---@field newest integer Latest possible insertion order
---@field transfers dotfiles.IndexLine[] Original copies, oldest transfer first

---@class dotfiles.IndexCandidates
---@field origins dotfiles.IndexOrigins
---@field last integer Earliest possible time of the latest pending transfer

---@class dotfiles.IndexLine
---@field source dotfiles.IndexSource
---@field git? string Encoding of Git's own copy of the text
---@field order integer Insertion order, or the earliest possible one after a sort
---@field group? dotfiles.IndexGroup Shared by copies that a sort could have swapped
---@field supplied? integer When the comparison supplied the text, before any moves
---@field copied? boolean The source contained this text when it was added
---@field origins? dotfiles.IndexOrigins Possible sources of identical lines after sorting
---@field was? {text: string, line?: dotfiles.IndexLine} The line before edits within it

---@class dotfiles.IndexState
---@field rows table<integer, dotfiles.IndexLine> Non-ASCII additions by zero-based row
---@field by dotfiles.IndexSource Comparison on screen during the last edit
---@field full? boolean The pane then matched that source without adding text
---@field old? boolean Its lines date from before the last write
---@field restored? table<string, dotfiles.IndexSource> Pane visible when undo restored each staged deletion

---@class dotfiles.IndexLines
---@field buf integer
---@field known dotfiles.IndexSource[] The first one owns every line without an entry
---@field source dotfiles.IndexSource Comparison on screen
---@field shown integer Version of the index buffer when it appeared
---@field text? string[] Copy of the index text, present only while tracking
---@field cut table<string, dotfiles.IndexLine> Lines removed in this comparison
---@field git table<string, true> Non-ASCII lines in Git's index
---@field encoding? string Encoding of Git's index
---@field had table<string, string> Encoding in which Git last had each non-ASCII line
---@field saved integer Undo number at the last write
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

local function all_ascii(lines)
  for _, line in ipairs(lines) do
    if not is_ascii(line) then
      return false
    end
  end
  return true
end

function Lines.new(buf)
  local self = setmetatable({ buf = buf, git = {}, had = {}, saved = -1 }, Lines)
  self:reset({ words = {} })
  return self
end

---@param source dotfiles.IndexSource
function Lines:reset(source, pane)
  self.known, self.state, self.edits = { source }, { rows = {}, by = source }, {}
  self.floor, self.order = 0, 0
  self.text, self.inserted, self.bytes, self.replayed = nil, nil, nil, nil
  self:watch(source, pane)
end

-- While a comparison is open a copied line can disappear from the source.
-- Reuse a snapshot across visits only while the pane is unchanged.
---@param source dotfiles.IndexSource
local function pane_words(source)
  local pane = source.pane
  if pane and api.nvim_buf_is_loaded(pane) then
    local tick = api.nvim_buf_get_changedtick(pane)
    if tick ~= source.tick then
      source.changed, source.tick = source.tick ~= nil, tick
      for _, line in ipairs(api.nvim_buf_get_lines(pane, 0, -1, false)) do
        if not is_ascii(line) then
          source.words[line] = tick
        end
      end
    end
  end
  return source.words
end

function Lines:watch(source, pane)
  self.source, self.cut = source, {}
  self.shown = api.nvim_buf_get_changedtick(self.buf)
  if
    source.pane ~= pane
    or source.changed
    or (pane and source.tick ~= api.nvim_buf_get_changedtick(pane))
  then
    source.pane, source.tick, source.words, source.changed = pane, nil, {}, nil
  end
  if self.text then
    pane_words(source)
  end
end

function Lines:edited()
  return self.shown ~= api.nvim_buf_get_changedtick(self.buf)
end

-- If the index and the first comparison disagree on encoding, even two
-- identical lines may have different sources. Otherwise wait for a switch.
function Lines:track(undo)
  if self.text then
    return
  end
  pane_words(self.source)
  self.floor = (undo or vim.fn.undotree(self.buf)).seq_last
  self.text = api.nvim_buf_get_lines(self.buf, 0, -1, false)
end

function Lines:show(base, fenc, pane)
  local source
  for _, known in ipairs(self.known) do
    if known.base == base and known.fenc == fenc then
      source = known
    end
  end
  if not source then
    source = { base = base, fenc = fenc, words = {} }
    if not self.text then
      local undo = vim.fn.undotree(self.buf)
      if not vim.bo[self.buf].modified and not next(undo.entries) then
        return self:reset(source, pane)
      end
      self:track(undo)
    end
    table.insert(self.known, source)
  end
  self:watch(source, pane)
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
---@param encoding string Encoding of the index
function Lines:staged(text, encoding)
  self.git, self.encoding = {}, encoding
  for _, line in ipairs(text) do
    if not is_ascii(line) then
      self.git[line] = true
      self.had[line] = self.encoding
    end
  end
end

-- Scan outwards from the inserted block once, checking the left side
-- first on a tie. Only remember positions for lines in the paste.
local function nearest_rows(lines, first, added)
  local nearest, missing = {}, 0
  for _, text in ipairs(added) do
    if nearest[text] == nil and not is_ascii(text) then
      nearest[text], missing = false, missing + 1
    end
  end
  local function visit(row)
    local text = lines[row]
    if nearest[text] == false then
      nearest[text], missing = row, missing - 1
    end
  end
  local left, right = first, first + #added + 1
  while missing > 0 and (left > 0 or right <= #lines) do
    visit(left)
    visit(right)
    left, right = left - 1, right + 1
  end
  return nearest
end

-- A line cut or copied within the index keeps its former source if the
-- comparison on screen never contained it.
---@param replaced? dotfiles.IndexLine Identical line in the range being replaced
function Lines:origin(text, replaced)
  local seen = pane_words(self.source)[text]
  -- A copy of a Git line can outlive the same text in the working file.
  if seen and (seen == self.source.tick or not self.git[text]) then
    return { source = self.source, copied = true }
  end
  if replaced then
    return replaced
  end
  -- A removed Git line must not hide a surviving copy from a different
  -- encoding. Prefer the pending source when a cut and a copy look alike.
  local cut = self.cut[text]
  if cut and not cut.git then
    return cut
  end
end

-- Lines without an entry were in Git or came from the first comparison.
-- A pending line can have the same text as one of Git's own.
function Lines:owner(line, text)
  if line then
    return line
  end
  if self.git[text] then
    return { source = self.source, git = self.encoding, order = 0 }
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
  if not is_ascii(before) and (not old or old.source ~= self.source or old.origins) then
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

-- A sort reorders the same lines. With :sort u it also removes duplicates.
-- In either case the lines kept their original text.
local function reordered(removed, added)
  if #added == 0 or #added > #removed then
    return false
  end
  local counts, kept = {}, {}
  for _, text in ipairs(removed) do
    counts[text] = (counts[text] or 0) + 1
  end
  for _, text in ipairs(added) do
    if not counts[text] or counts[text] == 0 then
      return false
    end
    counts[text], kept[text] = counts[text] - 1, true
  end
  -- :sort iu can keep just one spelling of otherwise identical lines.
  local folded
  for text in pairs(counts) do
    if not kept[text] then
      if not folded then
        folded = {}
        for _, line in ipairs(added) do
          folded[vim.fn.tolower(line)] = true
        end
      end
      if not folded[vim.fn.tolower(text)] then
        return false
      end
    end
  end
  return true
end

-- If k copies survive, the latest transfer is at least as recent as the
-- kth oldest one. Taking those k gives the earliest possible last transfer.
-- When all survive, this recovers the original transfers exactly.
local function take_transfer(line, used)
  local group = line.group
  if not group then
    return line
  end
  used[group] = (used[group] or 0) + 1
  return group.transfers[used[group]]
end

-- When every copy is still present, the sort cannot affect which
-- additions are newer than Git's copies. Recover their insertion orders
-- before subtracting Git's count. A second sort can expose an earlier one.
local function restore_intact(lines)
  local nested
  repeat
    local counts = {}
    for _, line in ipairs(lines) do
      if line.group then
        counts[line.group] = (counts[line.group] or 0) + 1
      end
    end
    nested = false
    local used = {}
    for i, line in ipairs(lines) do
      local group = line.group
      if group and counts[group] == #group.transfers then
        lines[i] = take_transfer(line, used)
        nested = nested or lines[i].group ~= nil
      end
    end
  until not nested
end

local function add_origin(possible, origin, last, copied)
  local prior = possible[origin]
  if prior then
    prior.last = math.max(prior.last, last)
    prior.copied = prior.copied or copied
  else
    possible[origin] = { last = last, copied = copied }
  end
end

local function add_origins(possible, line)
  if line.origins then
    for origin, info in pairs(line.origins) do
      add_origin(possible, origin, info.last, info.copied)
    end
  else
    add_origin(possible, line.git or line.source, line.supplied or 0, line.copied)
  end
end

local function by_transfer(a, b)
  return (a.supplied or 0) < (b.supplied or 0)
end

local function newest(line)
  return line.group and line.group.newest or line.order
end

-- :sort n and :sort! can report the same text with opposite copy order.
-- Keep the range of possible insertion times and the last transfer from
-- each source. A sort can conceal a newer copy even within a single pane.
function Lines:sort_origins(first, text, offsets)
  local possible, transfers = {}, {}
  for _, i in ipairs(offsets) do
    table.insert(transfers, self:owner(self.state.rows[first + i - 1], text))
  end
  restore_intact(transfers)
  local oldest, latest = math.huge, 0
  for _, line in ipairs(transfers) do
    oldest = math.min(oldest, line.order)
    latest = math.max(latest, newest(line))
    add_origins(possible, line)
  end
  if vim.tbl_count(possible) > 1 or oldest < latest then
    table.sort(transfers, by_transfer)
    return {
      origins = possible,
      order = oldest,
      group = { newest = latest, transfers = transfers },
      supplied = transfers[1].supplied or 0,
    }
  end
end

-- Prefer the same position for edits within a line. Sorts and filters
-- can move equal lines across one another without saying which is which.
function Lines:pair_equal(first, removed, added, sorted)
  local equal, unused, choices = {}, {}, {}
  for i = #removed, 1, -1 do
    local text = removed[i]
    if not sorted and added[i] == text then
      equal[i] = i
    elseif not is_ascii(text) then
      unused[text] = unused[text] or {}
      table.insert(unused[text], i)
    end
  end
  if sorted then
    for text, offsets in pairs(unused) do
      if #offsets > 1 then
        choices[text] = self:sort_origins(first, text, offsets)
      end
    end
  end
  for i, text in ipairs(added) do
    if not equal[i] and unused[text] then
      equal[i] = table.remove(unused[text])
    end
  end
  return equal, choices
end

function Lines:paired(first, text, index, choices)
  local line = self.state.rows[first + index - 1]
  if choices[text] then
    return vim.tbl_extend('force', self:owner(line, text), choices[text])
  end
  return line
end

---@param whole boolean Complete lines were replaced, not characters within them
function Lines:replace(rows, first, removed, added, whole)
  local old = self.state.rows
  local sorted = (whole or #added > 1) and reordered(removed, added)
  local equal, choices, kept = {}, {}, {}
  if sorted or not whole then
    equal, choices = self:pair_equal(first, removed, added, sorted)
  end
  for _, i in pairs(equal) do
    kept[i] = true
  end
  -- A replacement can carry an unchanged line along. Only a deletion leaves
  -- its lines available for a later paste.
  local displaced = #added == 0 and self.cut or {}
  for i, text in ipairs(removed) do
    if not kept[i] and not is_ascii(text) then
      displaced[text] = self:owner(old[first + i - 1], text)
    end
  end
  local nearest
  local function origin(text)
    local from = self:origin(text, displaced[text])
    if not from then
      nearest = nearest or nearest_rows(self.text, first, added)
      local row = nearest[text]
      from = row and self:owner(rows[row - 1], text) or self.cut[text] or { source = self.source }
    end
    return {
      source = from.source,
      git = from.git,
      copied = from.copied,
      origins = from.origins,
      order = self.order,
      supplied = from.supplied or (from.source == self.source and self.order or nil),
    }
  end
  for i, text in ipairs(added) do
    local row = first + i - 1
    if equal[i] then
      rows[row] = self:paired(first, text, equal[i], choices)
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
  local target = inserted.first - (first < inserted.first and #removed or 0)
  local sorted = not inserted.moving and reordered(removed, inserted.text)
  local equal, choices = self:pair_equal(first, removed, inserted.text, sorted)
  for i, j in pairs(equal) do
    rows[target + i - 1] = self:paired(first, inserted.text[i], j, choices)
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
  same = same and all_ascii(removed) and all_ascii(added)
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
      restored = self.state.restored,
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
  local reached, before = 0, self.state.restored or {}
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
      end
      if self.state.old then
        -- Undoing an unrelated edit in another pane must not claim a line
        -- restored earlier. Leave the stored state intact for future undo.
        local state, restored = self.state, {}
        for _, text in ipairs(self.text) do
          if self.had[text] and not self.git[text] then
            restored[text] = before[text] or self.source
          end
        end
        self.state = {
          rows = state.rows,
          by = state.by,
          full = state.full,
          restored = restored,
        }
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
    restored = self.state.restored,
  }
  if positions then
    state.rows = {}
    for row in pairs(positions) do
      state.rows[row] =
        { source = self.source, order = self.order, supplied = self.order, copied = true }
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
  local restored = self.state.restored and self.state.restored[text]
  if restored and not self.git[text] then
    return { source = restored, order = 0, git = self.had[text] }
  end
  -- The first comparison cannot have supplied text that it never contained.
  local git = self.git[text] and not pane_words(self.known[1])[text]
  return { source = self.known[1], order = 0, git = git and self.encoding or nil }
end

-- Git accounts for the oldest copies. Put the pending transfers first,
-- keeping every source that could still affect the write.
local function select_transfers(lines, count, possible)
  if #lines == 1 and not lines[1].origins then
    return
  end
  if count < #lines then
    restore_intact(lines)
  end
  table.sort(lines, function(a, b)
    return a.order > b.order
  end)
  local cutoff, outside = lines[count].order, -1
  for i = count + 1, #lines do
    local group = lines[i].group
    if group then
      outside = math.max(outside, group.newest)
    end
  end
  -- A sorted copy below the cutoff can displace one of the selected
  -- lines. For those slots use the oldest eligible transfers as a lower
  -- bound. A newer, unambiguous transfer must still determine the encoding.
  local used, competing, first = {}, {}, nil
  for i, line in ipairs(lines) do
    if newest(line) >= cutoff then
      if line.origins or line.order <= outside then
        add_origins(possible, line)
      end
      if line.order <= outside then
        first = first or i
        table.insert(competing, take_transfer(line, used))
      elseif i <= count then
        lines[i] = take_transfer(line, used)
      end
    end
  end
  if first then
    table.sort(competing, by_transfer)
    for i = first, count do
      lines[i] = competing[i - first + 1]
    end
  end
end

---@class dotfiles.IndexHunk
---@field counts table<string, integer>
---@field copied? boolean At least one line came from the pane rather than being typed

-- Count duplicates rather than guessing which copy Git already has. The
-- latest additions are the pending ones.
---@param positions table<integer, string> Non-ASCII lines by zero-based row
---@param remaining table<string, integer> Occurrences beyond those in Git
---@param follow boolean Whether copies of Git's own lines can keep the index encoding
---@return table<dotfiles.IndexSource, dotfiles.IndexHunk> sources
---@return dotfiles.IndexSource? latest The source of the most recent addition
---@return dotfiles.IndexCandidates? possible Sources of pending lines a sort might have swapped
function Lines:pending(positions, remaining, follow)
  local found, sources, possible = {}, {}, {}
  local latest
  for row, text in pairs(positions) do
    if remaining[text] then
      found[text] = found[text] or {}
      table.insert(found[text], self.state.rows[row] or self:unrecorded(text))
    end
  end
  for text, lines in pairs(found) do
    local count = remaining[text]
    select_transfers(lines, count, possible)
    for i = 1, count do
      local line = lines[i]
      if not (follow and line.git == self.encoding) then
        local hunk = sources[line.source] or { counts = {} }
        hunk.counts[text] = (hunk.counts[text] or 0) + 1
        hunk.copied = hunk.copied or line.copied
        sources[line.source] = hunk
        -- Moving a hunk changes insertion order, not when it was supplied.
        if not latest or (line.supplied or 0) > (latest.supplied or 0) then
          latest = line
        end
      end
    end
  end
  local candidates
  if next(possible) then
    candidates = { origins = possible, last = latest and latest.supplied or 0 }
  end
  return sources, latest and latest.source, candidates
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
