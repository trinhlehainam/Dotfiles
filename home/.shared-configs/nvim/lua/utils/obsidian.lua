---@diagnostic disable: undefined-global
local M = {}

---@param bufname string
---@return string
local function start_dir_from_bufname(bufname)
  if bufname == '' or bufname:match('^%a[%w+.-]*://') then
    return vim.fn.getcwd()
  end

  local ok, dir = pcall(vim.fs.dirname, bufname)
  return (ok and dir) or vim.fn.getcwd()
end

---@param bufname string
---@return string|nil
function M.vault_root_from_bufname(bufname)
  local start_dir = start_dir_from_bufname(bufname)

  local obsidian_dirs = vim.fs.find('.obsidian', {
    path = start_dir,
    upward = true,
    follow = true,
    type = 'directory',
    limit = 1,
  })

  local obsidian_dir = obsidian_dirs[1]
  if not obsidian_dir then
    return nil
  end

  return vim.fs.dirname(obsidian_dir)
end

---@param bufnr? integer
---@return string|nil
function M.vault_root(bufnr)
  bufnr = bufnr or 0
  return M.vault_root_from_bufname(vim.api.nvim_buf_get_name(bufnr))
end

---@param bufnr? integer
---@return boolean
function M.is_vault(bufnr)
  return M.vault_root(bufnr) ~= nil
end

local TYPING_PAUSE_MS = 300
local POLL_MS = 50
local previous, settled

---@param context blink.cmp.Context
---@return string|nil
local function text_before_cursor(context)
  local cursor = vim.api.nvim_win_get_cursor(0)
  if vim.api.nvim_get_current_buf() == context.bufnr and cursor[1] == context.cursor[1] then
    return vim.api.nvim_get_current_line():sub(1, cursor[2])
  end
end

---Let blink's LSP source search for a link once typing pauses. obsidian.nvim answers each request by
---searching the vault and parsing every matching note on the main loop.
---@param source blink.cmp.Source
---@param context blink.cmp.Context
---@param callback fun(response?: blink.cmp.CompletionResponse)
---@return (fun(): nil)|nil cancel
function M.complete_after_pause(source, context, callback)
  local requested = context.line:sub(1, context.cursor[2])
  if not vim.b[context.bufnr].obsidian_buffer or not requested:find('%[%[[^%[%]]+$') then
    return source:get_completions(context, callback)
  end

  local function search()
    return source:get_completions(context, function(response)
      previous = { id = context.id, response = response }
      callback(response)
    end)
  end
  local already_paused = requested == settled
  settled = nil
  if already_paused then
    return search()
  end

  local timer = assert(vim.uv.new_timer())
  local cancel_search, on_close
  local function stop()
    if not timer:is_closing() then
      timer:close()
      vim.api.nvim_del_autocmd(on_close)
    end
  end

  -- Blink can drop its queue without cancelling the provider. A menu with
  -- no matches also closes, but its completion context is still active.
  on_close = vim.api.nvim_create_autocmd('User', {
    pattern = 'BlinkCmpMenuClose',
    callback = function()
      if not require('blink.cmp').is_active() then
        stop()
      end
    end,
  })

  local text, changed_at = requested, vim.uv.now()
  timer:start(
    POLL_MS,
    POLL_MS,
    vim.schedule_wrap(function()
      if timer:is_closing() then
        return
      end
      local current = text_before_cursor(context)
      if current ~= text then
        text, changed_at = current, vim.uv.now()
      elseif vim.uv.now() - changed_at >= TYPING_PAUSE_MS then
        stop()
        if text == requested then
          cancel_search = search()
        else
          -- blink asks for the new text once this request ends. Keep its menu until then.
          settled = text
          callback(previous and previous.id == context.id and previous.response or nil)
        end
      end
    end)
  )

  return function()
    stop()
    if cancel_search then
      cancel_search()
    end
  end
end

return M
