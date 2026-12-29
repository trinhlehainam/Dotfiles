-- Intelephense lifecycle: reindex commands and unused-reference diagnostics.
-- Each reference count makes the server search every project file that contains the
-- name, so counts wait for a save or a pause and stop at the next edit.
local log = require('utils.log')
local lsp_codelens = require('utils.lsp_codelens')
local Methods = vim.lsp.protocol.Methods

local CACHE_PATH = vim.fn.stdpath('cache') .. '/intelephense'
local STOP_TIMEOUT = 5000
local POLL_INTERVAL = 50
local UNUSED_REFS_DELAY_MS = 100
local UNUSED_REFS_PAUSE_MS = 3000
-- A quiet index may still be running. Use provisional counts until it reports completion.
local INDEXING_SILENCE_MS = 30000

local INDEX_COMMAND = 'IntelephenseIndexWorkspace'

---@class dotfiles.IntelephenseUnusedRefsState
---@field timer? uv.uv_timer_t
---@field refresh_seq integer
---@field stale boolean The hints do not cover the current text yet.
---@field awaiting_index? integer Client whose next indexing end can correct provisional counts.
---@field replaced table<integer, table<lsp.CodeLens, true>> Old lenses excluded from reuse per client.
---@field running? { client: vim.lsp.Client, ids: table<integer, true> } Requests of a refresh.

local commands_registered = false
---@type table<integer, table<integer, true>>
local active_clients = {}
---@type table<integer, integer> Clients still indexing, with the time of their last report.
local indexing = {}
---@type table<integer, true> Clients that finished indexing at least once.
local indexed = {}
---@type table<integer, dotfiles.IntelephenseUnusedRefsState>
local unused_refs_states = {}
local unused_refs_augroup =
  vim.api.nvim_create_augroup('dotfiles-intelephense-unused-refs', { clear = true })

---Restart to reindex; a bang also clears the cache after shutdown.
local function register_commands_once()
  if commands_registered then
    return
  end

  vim.api.nvim_create_user_command(INDEX_COMMAND, function(opts)
    local clear_cache = opts.bang

    local client = vim.lsp.get_clients({ bufnr = 0, name = 'intelephense' })[1]
    if not client then
      log.warn('Intelephense is not running in this workspace.', 'Intelephense')
      return
    end

    local root_dir = client.config.root_dir
    -- Force-stopping while the server writes its cache can corrupt it.
    client:stop(false)

    local stopped = vim.wait(STOP_TIMEOUT, function()
      return client:is_stopped()
    end, POLL_INTERVAL)

    if not stopped then
      log.error('Could not stop Intelephense before reindexing.', 'Intelephense')
      return
    end

    -- Reindex options apply only to this restart.
    local base_config = vim.lsp.config['intelephense'] or {}
    vim.lsp.start(vim.tbl_deep_extend('force', base_config, {
      root_dir = root_dir,
      init_options = {
        storagePath = CACHE_PATH,
        clearCache = clear_cache,
      },
    }))
  end, { bang = true, desc = 'Intelephense: Reindex workspace (! clears cache)' })

  commands_registered = true
end

---Defer removal so a replacement client can keep the shared command.
local function unregister_commands()
  vim.schedule(function()
    if next(active_clients) ~= nil then
      return
    end

    pcall(vim.api.nvim_del_user_command, INDEX_COMMAND)
    commands_registered = false
  end)
end

local unused_refs_ns = vim.api.nvim_create_namespace('intelephense_unused_refs')

---Read a PHP symbol at a zero-based byte position.
---@param bufnr integer
---@param line integer
---@param col integer
---@return string?
local function get_symbol_at(bufnr, line, col)
  local lines = vim.api.nvim_buf_get_lines(bufnr, line, line + 1, false)
  if not lines[1] then
    return nil
  end
  local text = lines[1]:sub(col + 1)
  return text:match('^%$?[%w_]+')
end

---@param bufnr integer
---@param lens lsp.CodeLens
---@param client vim.lsp.Client
---@return integer
local function lens_start_col(bufnr, lens, client)
  local ok, range = pcall(function()
    return vim.range.lsp(bufnr, lens.range, client.offset_encoding)
  end)
  if ok and range and type(range.start_col) == 'number' then
    return range.start_col
  end

  return lens.range.start.character
end

---@param bufnr integer
---@param client vim.lsp.Client
---@param lenses lsp.CodeLens[]?
local function set_unused_reference_diagnostics(bufnr, client, lenses)
  local client_id = client.id
  -- Avoid adding unused-symbol hints on lines the server already diagnoses.
  local existing =
    vim.diagnostic.get(bufnr, { namespace = vim.lsp.diagnostic.get_namespace(client_id) })
  local diag_lines = vim.iter(existing):fold({}, function(acc, d)
    acc[d.lnum] = true
    return acc
  end)
  local has_existing = next(diag_lines) ~= nil

  local diagnostics = vim.iter(lenses or {}):fold({}, function(acc, lens)
    local cmd = lens.command
    if cmd and cmd.title and cmd.title:match('^0 References') then
      local pos = lens.range.start
      if not has_existing or not diag_lines[pos.line] then
        local col = lens_start_col(bufnr, lens, client)
        local symbol = get_symbol_at(bufnr, pos.line, col) or 'symbol'
        acc[#acc + 1] = {
          lnum = pos.line,
          col = col,
          message = ("Symbol '%s' is declared but not used."):format(symbol),
          severity = vim.diagnostic.severity.HINT,
          source = 'intelephense',
          code = 'P1003',
        }
      end
    end
    return acc
  end)

  vim.diagnostic.set(unused_refs_ns, bufnr, diagnostics)
end

---Clear these hints without removing server diagnostics.
---@param bufnr integer
local function clear_unused_reference_diagnostics(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.diagnostic.set(unused_refs_ns, bufnr, {})
  end
end

---Stop the timer and the running refresh. The old hints stay and move with the text.
---@param state dotfiles.IntelephenseUnusedRefsState
local function cancel_unused_reference_refresh(state)
  if state.timer and not state.timer:is_closing() then
    state.timer:close()
  end
  state.timer = nil
  state.refresh_seq = state.refresh_seq + 1
  local running = state.running
  -- Cleared first, so that LspRequest can tell a cancellation from outside.
  state.running = nil
  for request_id in pairs(running and running.ids or {}) do
    running.client:cancel_request(request_id)
  end
end

---@param bufnr integer
---@param state? dotfiles.IntelephenseUnusedRefsState
local function clear_unused_reference_state(bufnr, state)
  local current_state = unused_refs_states[bufnr]
  if not current_state or (state and current_state ~= state) then
    return
  end

  cancel_unused_reference_refresh(current_state)
  unused_refs_states[bufnr] = nil
end

---@param bufnr integer
---@param state dotfiles.IntelephenseUnusedRefsState
---@param seq integer
---@return boolean
local function is_unused_reference_refresh_current(bufnr, state, seq)
  return vim.api.nvim_buf_is_valid(bufnr)
    and unused_refs_states[bufnr] == state
    and state.refresh_seq == seq
end

---@param bufnr integer
---@param client_id integer
---@return lsp.CodeLens[]
local function get_cached_codelenses(bufnr, client_id)
  local results
  if lsp_codelens.is_active(bufnr) then
    results = lsp_codelens.get({ bufnr = bufnr, client_id = client_id })
  else
    results = vim.lsp.codelens.get({ bufnr = bufnr, client_id = client_id })
  end

  local lenses = {}
  for _, item in ipairs(results) do
    local lens = item.lens or item
    lenses[#lenses + 1] = lens
  end

  return lenses
end

---@param client_id integer
---@return table<integer, true>?
local function prune_active_client_buffers(client_id)
  local bufnrs = active_clients[client_id]
  if not bufnrs then
    return nil
  end

  for bufnr in pairs(bufnrs) do
    if not vim.api.nvim_buf_is_valid(bufnr) then
      bufnrs[bufnr] = nil
    end
  end

  if next(bufnrs) == nil then
    active_clients[client_id] = nil
    return nil
  end

  active_clients[client_id] = bufnrs
  return bufnrs
end

---@param client_id integer
---@param bufnr integer
local function track_active_client_buffer(client_id, bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local bufnrs = prune_active_client_buffers(client_id) or {}
  bufnrs[bufnr] = true
  active_clients[client_id] = bufnrs
end

---@param client_id integer
---@param bufnr integer
local function untrack_active_client_buffer(client_id, bufnr)
  local bufnrs = prune_active_client_buffers(client_id)
  if not bufnrs then
    return
  end

  bufnrs[bufnr] = nil
  if next(bufnrs) == nil then
    active_clients[client_id] = nil
    return
  end

  active_clients[client_id] = bufnrs
end

---@param bufnr integer
local function untrack_buffer_from_all_active_clients(bufnr)
  for client_id in pairs(active_clients) do
    untrack_active_client_buffer(client_id, bufnr)
  end
end

---@param bufnr integer
---@return boolean
local has_active_client_in_buffer

---@param bufnr integer
---@return boolean
local function is_displayed(bufnr)
  return #vim.fn.win_findbuf(bufnr) > 0
end

---The renderer resolves the visible lenses first; their counts are reused.
---@param bufnr integer
---@param client vim.lsp.Client
---@return boolean
local function is_renderer_busy(bufnr, client)
  return vim.iter(pairs(client.requests)):any(function(_, request)
    return request.bufnr == bufnr
      and request.type == 'pending'
      and (
        request.method == Methods.textDocument_codeLens
        or request.method == Methods.codeLens_resolve
      )
  end)
end

---@param lenses lsp.CodeLens[]
---@param rendered lsp.CodeLens[]
---@param replaced? table<lsp.CodeLens, true>
local function reuse_rendered_counts(lenses, rendered, replaced)
  local by_line = {}
  for _, lens in ipairs(rendered) do
    if lens.command and lens.command.title ~= '' and replaced and not replaced[lens] then
      local line = lens.range.start.line
      by_line[line] = by_line[line] or {}
      table.insert(by_line[line], lens)
    end
  end
  for _, lens in ipairs(lenses) do
    for _, known in ipairs(not lens.command and by_line[lens.range.start.line] or {}) do
      if vim.deep_equal(known.data, lens.data) then
        lens.command = known.command
      end
    end
  end
end

---@type fun(bufnr: integer, state: dotfiles.IntelephenseUnusedRefsState, delay: integer)
local schedule_unused_reference_refresh

---@param bufnr integer
---@param client vim.lsp.Client
---@param state dotfiles.IntelephenseUnusedRefsState
local function refresh_unused_reference_diagnostics(bufnr, client, state)
  local seq = state.refresh_seq
  local running = { client = client, ids = {} }
  state.running = running

  -- A request can fail or call back before it returns.
  ---@param method string
  ---@param params table
  ---@param on_reply fun(err?: lsp.ResponseError, result?: any)
  local function send(method, params, on_reply)
    local settled, request_id = false, nil
    local function settle(err, result)
      if settled or not is_unused_reference_refresh_current(bufnr, state, seq) then
        return
      end
      settled = true
      if request_id then
        running.ids[request_id] = nil
      end
      on_reply(err, result)
    end

    local ok
    ok, request_id = client:request(method, params, settle, bufnr)
    if not ok then
      settle({ code = vim.lsp.protocol.ErrorCodes.InternalError, message = 'not sent' })
    elseif request_id and not settled then
      running.ids[request_id] = true
    end
  end

  local failed = false
  ---@param lenses lsp.CodeLens[]
  local function publish(lenses)
    state.running = nil
    -- A server may never report indexing. Recheck successful fallback counts
    -- on a late end signal, without repeating them on every save or window entry.
    state.stale = failed
    local provisional = indexing[client.id] or not indexed[client.id]
    state.awaiting_index = provisional and client.id or nil
    set_unused_reference_diagnostics(bufnr, client, lenses)
  end

  local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
  send(Methods.textDocument_codeLens, params, function(err, lenses)
    if err then
      state.running = nil
      return -- Keep the old hints until the next save, pause or edit.
    end

    lenses = lenses or {}
    reuse_rendered_counts(
      lenses,
      get_cached_codelenses(bufnr, client.id),
      state.replaced[client.id]
    )
    local can_resolve = client:supports_method(Methods.codeLens_resolve, bufnr)
    local unresolved = vim.tbl_filter(function(index)
      return can_resolve and not lenses[index].command
    end, vim.tbl_keys(lenses))
    local pending = #unresolved
    if pending == 0 then
      publish(lenses)
      return
    end
    -- Together, because the server shares parsed files between running searches.
    for _, index in ipairs(unresolved) do
      send(Methods.codeLens_resolve, lenses[index], function(resolve_err, lens)
        if resolve_err or not lens then
          failed = true
        else
          lenses[index] = lens
        end
        pending = pending - 1
        if pending == 0 then
          publish(lenses)
        end
      end)
    end
  end)
end

---@param bufnr integer
---@param state dotfiles.IntelephenseUnusedRefsState
---@param delay integer
schedule_unused_reference_refresh = function(bufnr, state, delay)
  cancel_unused_reference_refresh(state)
  local seq = state.refresh_seq
  state.timer = vim.defer_fn(function()
    if not is_unused_reference_refresh_current(bufnr, state, seq) then
      return
    end
    state.timer = nil
    local client = vim.lsp.get_clients({ bufnr = bufnr, name = 'intelephense' })[1]
    if not client or not client:supports_method(Methods.textDocument_codeLens, bufnr) then
      clear_unused_reference_diagnostics(bufnr)
      return
    end
    if not is_displayed(bufnr) then
      return -- BufWinEnter schedules stale buffers again.
    end

    local reported = indexing[client.id]
    local wait = reported and reported + INDEXING_SILENCE_MS - vim.uv.now() or 0
    if wait > 0 then
      -- The end of indexing schedules stale buffers sooner.
      schedule_unused_reference_refresh(bufnr, state, math.min(wait, UNUSED_REFS_PAUSE_MS))
    elseif is_renderer_busy(bufnr, client) then
      schedule_unused_reference_refresh(bufnr, state, UNUSED_REFS_DELAY_MS)
    else
      refresh_unused_reference_diagnostics(bufnr, client, state)
    end
  end, delay)
end

---Track edits and detach events once per buffer to refresh and clean up hints.
---@param bufnr integer
local function attach_unused_reference_updates_once(bufnr)
  if unused_refs_states[bufnr] then
    return
  end

  local state = { refresh_seq = 0, stale = true, replaced = {} }
  unused_refs_states[bufnr] = state
  pcall(vim.api.nvim_clear_autocmds, { group = unused_refs_augroup, buffer = bufnr })
  vim.api.nvim_create_autocmd({ 'BufWritePost', 'BufWinEnter' }, {
    group = unused_refs_augroup,
    buffer = bufnr,
    callback = function()
      -- A running refresh already covers the current text.
      if state.stale and not state.running then
        schedule_unused_reference_refresh(bufnr, state, UNUSED_REFS_DELAY_MS)
      end
    end,
  })
  vim.api.nvim_create_autocmd('LspRequest', {
    group = unused_refs_augroup,
    buffer = bufnr,
    callback = function(args)
      local client_id = args.data.client_id
      local buffers = active_clients[client_id]
      if not buffers or not buffers[bufnr] then
        return
      end
      -- The renderer cancels every lens request of the buffer when it is switched off or
      -- asks again. Neovim does not pass the reply on, so start the refresh again.
      local request, running = args.data.request, state.running
      local is_own = running
        and running.client.id == client_id
        and running.ids[args.data.request_id]
      if is_own and request.type == 'cancel' then
        schedule_unused_reference_refresh(bufnr, state, UNUSED_REFS_DELAY_MS)
      elseif
        not is_own
        and request.type == 'complete'
        and request.method == Methods.textDocument_codeLens
      then
        -- This precedes the renderer's handler, which keeps the old lenses after an error.
        local replaced = {}
        for _, lens in ipairs(get_cached_codelenses(bufnr, client_id)) do
          replaced[lens] = true
        end
        state.replaced[client_id] = replaced
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWinLeave', {
    group = unused_refs_augroup,
    buffer = bufnr,
    -- The buffer still counts as displayed during the event.
    callback = vim.schedule_wrap(function()
      if unused_refs_states[bufnr] == state and not is_displayed(bufnr) then
        cancel_unused_reference_refresh(state)
      end
    end),
  })
  vim.api.nvim_create_autocmd('LspDetach', {
    group = unused_refs_augroup,
    buffer = bufnr,
    callback = function(args)
      local client_id = args.data and args.data.client_id
      if not client_id then
        return
      end

      local client = vim.lsp.get_client_by_id(client_id)
      if client and client.name ~= 'intelephense' then
        return
      end

      untrack_active_client_buffer(client_id, args.buf)
      state.replaced[client_id] = nil
      if not has_active_client_in_buffer(args.buf) then
        clear_unused_reference_state(args.buf)
        clear_unused_reference_diagnostics(args.buf)
      elseif state.stale or state.awaiting_index == client_id then
        -- A replacement must finish unanswered requests or correct provisional counts.
        state.stale = true
        state.awaiting_index = nil
        schedule_unused_reference_refresh(args.buf, state, UNUSED_REFS_DELAY_MS)
      end

      if next(active_clients) == nil then
        unregister_commands()
      end
    end,
  })
  local attached = vim.api.nvim_buf_attach(bufnr, false, {
    on_lines = function(_, buf)
      if unused_refs_states[buf] ~= state then
        return true
      end

      state.stale, state.replaced = true, {}
      schedule_unused_reference_refresh(buf, state, UNUSED_REFS_PAUSE_MS)
    end,
    on_reload = function(_, buf)
      if unused_refs_states[buf] ~= state then
        return true
      end

      state.stale, state.replaced = true, {}
      schedule_unused_reference_refresh(buf, state, UNUSED_REFS_DELAY_MS)
    end,
    on_detach = function(_, buf)
      untrack_buffer_from_all_active_clients(buf)
      pcall(vim.api.nvim_clear_autocmds, { group = unused_refs_augroup, buffer = buf })
      clear_unused_reference_state(buf, state)
    end,
  })

  if not attached and unused_refs_states[bufnr] == state then
    unused_refs_states[bufnr] = nil
  end
end

---Drop stale buffer entries while checking client ownership.
---@param bufnr integer
---@return boolean
has_active_client_in_buffer = function(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    untrack_buffer_from_all_active_clients(bufnr)
    return false
  end

  for client_id in pairs(active_clients) do
    local active_bufnrs = prune_active_client_buffers(client_id)
    if active_bufnrs and active_bufnrs[bufnr] then
      return true
    end
  end

  return false
end

vim.api.nvim_create_autocmd('LspProgress', {
  group = unused_refs_augroup,
  callback = function(args)
    local client_id = args.data.client_id
    local client = vim.lsp.get_client_by_id(client_id)
    local value = args.data.params.value
    if not client or client.name ~= 'intelephense' or type(value) ~= 'table' then
      return
    end

    -- Intelephense reports progress only for indexing.
    local bufnrs = active_clients[client_id] or {}
    if value.kind == 'report' then
      indexing[client_id] = indexing[client_id] and vim.uv.now()
      return
    elseif value.kind == 'begin' then
      indexing[client_id] = vim.uv.now()
      for bufnr in pairs(bufnrs) do
        local state = unused_refs_states[bufnr]
        if state and state.stale then
          schedule_unused_reference_refresh(bufnr, state, UNUSED_REFS_PAUSE_MS)
        end
      end
      return
    end

    indexing[client_id] = nil
    if not indexed[client_id] then
      indexed[client_id] = true
      -- The first lens list is requested before the server has read its settings and is
      -- empty, and counts made while indexing are too low. Ask again.
      vim.lsp.handlers[Methods.workspace_codeLens_refresh](nil, nil, args.data)
      for bufnr in pairs(bufnrs) do
        lsp_codelens.refresh(bufnr)
      end
    end
    for bufnr in pairs(bufnrs) do
      local state = unused_refs_states[bufnr]
      if state and (state.stale or state.awaiting_index == client_id) then
        state.stale = true
        state.awaiting_index = nil
        -- Counts drawn during indexing can be just as incomplete as our own.
        state.replaced[client_id] = nil
        schedule_unused_reference_refresh(bufnr, state, UNUSED_REFS_DELAY_MS)
      end
    end
  end,
})

---@type vim.lsp.Config
return {
  init_options = { storagePath = CACHE_PATH },
  on_attach = function(client, bufnr)
    track_active_client_buffer(client.id, bufnr)
    if client:supports_method(Methods.textDocument_codeLens, bufnr) then
      attach_unused_reference_updates_once(bufnr)
      local state = unused_refs_states[bufnr]
      if state then
        -- Indexing starts shortly after a server's first attach. Its end starts the refresh.
        state.stale = true
        local delay = indexed[client.id] and UNUSED_REFS_DELAY_MS or UNUSED_REFS_PAUSE_MS
        schedule_unused_reference_refresh(bufnr, state, delay)
      end
    end
    register_commands_once()
  end,

  -- on_exit can run in a fast event; editor cleanup must be scheduled.
  on_exit = vim.schedule_wrap(function(_, _, client_id)
    local bufnrs = prune_active_client_buffers(client_id) or {}
    active_clients[client_id] = nil
    indexing[client_id], indexed[client_id] = nil, nil

    for bufnr in pairs(bufnrs) do
      if not has_active_client_in_buffer(bufnr) then
        clear_unused_reference_state(bufnr)
        if vim.api.nvim_buf_is_valid(bufnr) then
          clear_unused_reference_diagnostics(bufnr)
        end
      end
    end

    if next(active_clients) == nil then
      unregister_commands()
    end
  end),
}
