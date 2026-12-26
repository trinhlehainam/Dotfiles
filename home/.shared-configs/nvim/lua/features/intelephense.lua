-- Intelephense lifecycle: reindex commands and unused-reference diagnostics.
-- Reuse completed CodeLens results; sequence numbers reject stale replies.
local log = require('utils.log')
local lsp_codelens = require('utils.lsp_codelens')
local Methods = vim.lsp.protocol.Methods

local CACHE_PATH = vim.fn.stdpath('cache') .. '/intelephense'
local STOP_TIMEOUT = 5000
local POLL_INTERVAL = 50
local UNUSED_REFS_REFRESH_DELAY_MS = 100
local UNUSED_REFS_FALLBACK_DELAY_MS = 800

local INDEX_COMMAND = 'IntelephenseIndexWorkspace'

---@class dotfiles.IntelephenseUnusedRefsState
---@field timer? uv.uv_timer_t
---@field refresh_seq? integer
---@field pending table<string, integer> Shared request key to buffer changedtick.

local commands_registered = false
---@type table<integer, table<integer, true>>
local active_clients = {}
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

---@param state dotfiles.IntelephenseUnusedRefsState
local function reset_unused_reference_refresh_timer(state)
  local timer = state.timer
  if not timer then
    return
  end

  state.timer = nil
  if timer:is_closing() then
    return
  end

  timer:stop()
  timer:close()
end

---@param bufnr integer
---@param state? dotfiles.IntelephenseUnusedRefsState
local function clear_unused_reference_state(bufnr, state)
  local current_state = unused_refs_states[bufnr]
  if not current_state or (state and current_state ~= state) then
    return
  end

  reset_unused_reference_refresh_timer(current_state)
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
---@param client vim.lsp.Client
---@param state dotfiles.IntelephenseUnusedRefsState
---@param seq integer
---@param lenses lsp.CodeLens[]?
---@param on_done fun(resolved_lenses: lsp.CodeLens[])
local function resolve_unused_reference_lenses(bufnr, client, state, seq, lenses, on_done)
  local resolved_lenses = lenses or {}
  if not client:supports_method(Methods.codeLens_resolve, bufnr) then
    on_done(resolved_lenses)
    return
  end

  -- A request can fail or call back before the next request is dispatched.
  local pending = 0
  for _, lens in ipairs(resolved_lenses) do
    if not lens.command then
      pending = pending + 1
    end
  end
  if pending == 0 then
    on_done(resolved_lenses)
    return
  end

  -- Replies replace list entries. Keep the provider's list intact without
  -- duplicating every range, command and opaque server payload.
  resolved_lenses = vim.list_extend({}, resolved_lenses)
  for index, lens in ipairs(resolved_lenses) do
    if not lens.command then
      local settled = false
      local function settle(err, resolved_lens)
        if settled or not is_unused_reference_refresh_current(bufnr, state, seq) then
          return
        end

        settled = true
        pending = pending - 1
        if not err and resolved_lens then
          resolved_lenses[index] = resolved_lens
        end

        if pending == 0 then
          on_done(resolved_lenses)
        end
      end

      if not client:request(Methods.codeLens_resolve, lens, settle, bufnr) then
        settle()
      end
    end
  end
end

---@param bufnr integer
---@param client vim.lsp.Client
---@param state dotfiles.IntelephenseUnusedRefsState
---@param seq integer
---@param lenses lsp.CodeLens[]?
local function apply_unused_reference_diagnostics(bufnr, client, state, seq, lenses)
  resolve_unused_reference_lenses(bufnr, client, state, seq, lenses, function(resolved_lenses)
    if not is_unused_reference_refresh_current(bufnr, state, seq) then
      return
    end

    set_unused_reference_diagnostics(bufnr, client, resolved_lenses)
  end)
end

---@param bufnr integer
---@param client vim.lsp.Client
---@param state dotfiles.IntelephenseUnusedRefsState
---@param seq integer
local function request_unused_reference_diagnostics(bufnr, client, state, seq)
  local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
  local ok, request_id = client:request(Methods.textDocument_codeLens, params, function(err, lenses)
    if not is_unused_reference_refresh_current(bufnr, state, seq) then
      return
    end

    state.timer = nil
    if err then
      clear_unused_reference_diagnostics(bufnr)
      return
    end

    apply_unused_reference_diagnostics(bufnr, client, state, seq, lenses)
  end, bufnr)
  if ok and request_id then
    -- This reply handles diagnostics directly; it does not populate the shared cache.
    state.pending[client.id .. ':' .. request_id] = nil
  end
end

---@param bufnr integer
---@param state dotfiles.IntelephenseUnusedRefsState
---@param previous_lenses? lsp.CodeLens[] Cache before a shared response handler runs.
local function schedule_unused_reference_refresh(bufnr, state, previous_lenses)
  if not vim.api.nvim_buf_is_valid(bufnr) or unused_refs_states[bufnr] ~= state then
    return
  end

  reset_unused_reference_refresh_timer(state)
  state.refresh_seq = (state.refresh_seq or 0) + 1
  local seq = state.refresh_seq
  -- Edits only invalidate/debounce. Do not scan or sort every lens on each keystroke.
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
    if previous_lenses then
      local lenses = get_cached_codelenses(bufnr, client.id)
      -- Failed/discarded responses leave the old cache intact. Compare lens identities,
      -- not their contents: a successful refresh can legitimately return identical data.
      local changed = #lenses ~= #previous_lenses
      for index, lens in ipairs(lenses) do
        changed = changed or lens ~= previous_lenses[index]
      end
      if changed then
        apply_unused_reference_diagnostics(bufnr, client, state, seq, lenses)
        return
      end
    end
    -- Also covers disabled rendering and empty caches whose freshness is unknown.
    request_unused_reference_diagnostics(bufnr, client, state, seq)
  end, previous_lenses and UNUSED_REFS_REFRESH_DELAY_MS or UNUSED_REFS_FALLBACK_DELAY_MS)
end

---Track edits and detach events once per buffer to refresh and clean up hints.
---@param bufnr integer
local function attach_unused_reference_updates_once(bufnr)
  if unused_refs_states[bufnr] then
    return
  end

  local state = { pending = {} }
  unused_refs_states[bufnr] = state
  pcall(vim.api.nvim_clear_autocmds, { group = unused_refs_augroup, buffer = bufnr })
  vim.api.nvim_create_autocmd('LspRequest', {
    group = unused_refs_augroup,
    buffer = bufnr,
    callback = function(args)
      local data = args.data
      local request = data.request
      if request.method ~= Methods.textDocument_codeLens then
        return
      end
      local client = vim.lsp.get_client_by_id(data.client_id)
      if not client or client.name ~= 'intelephense' then
        return
      end
      local key = data.client_id .. ':' .. data.request_id
      if request.type == 'pending' then
        state.pending[key] = vim.api.nvim_buf_get_changedtick(bufnr)
      else
        local changedtick = state.pending[key]
        state.pending[key] = nil
        if
          request.type == 'complete' and changedtick == vim.api.nvim_buf_get_changedtick(bufnr)
        then
          -- LspRequest precedes the response handler, so capture the old cache here.
          schedule_unused_reference_refresh(bufnr, state, get_cached_codelenses(bufnr, client.id))
        end
      end
    end,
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
      if not has_active_client_in_buffer(args.buf) then
        clear_unused_reference_state(args.buf)
        clear_unused_reference_diagnostics(args.buf)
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

      schedule_unused_reference_refresh(buf, state)
    end,
    on_reload = function(_, buf)
      if unused_refs_states[buf] ~= state then
        return true
      end

      schedule_unused_reference_refresh(buf, state)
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

---@type vim.lsp.Config
return {
  init_options = { storagePath = CACHE_PATH },
  on_attach = function(client, bufnr)
    track_active_client_buffer(client.id, bufnr)
    if client:supports_method(Methods.textDocument_codeLens, bufnr) then
      attach_unused_reference_updates_once(bufnr)
      local state = unused_refs_states[bufnr]
      if state then
        schedule_unused_reference_refresh(bufnr, state)
      end
    end
    register_commands_once()
  end,

  -- on_exit can run in a fast event; editor cleanup must be scheduled.
  on_exit = vim.schedule_wrap(function(_, _, client_id)
    local bufnrs = prune_active_client_buffers(client_id) or {}
    active_clients[client_id] = nil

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
