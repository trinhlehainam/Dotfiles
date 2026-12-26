local common = require('utils.common')
local conform = require('conform')
local project = require('configs.project')
local formatters_by_ft = vim.deepcopy(require('configs.lsp').formatters)

local base_star_formatters = vim.deepcopy(formatters_by_ft['*'] or {})
formatters_by_ft['*'] = function(bufnr)
  return common.merge_unique_strings(base_star_formatters, project.get_project_formatters(bufnr))
end

-- These formatters start PHP, Node.js or .NET for every run, which often takes longer than the 500 ms
-- that a save may block. Run them after the write, at most eight at a time to limit memory in :wa.
local slow_filetypes = { php = true, blade = true, cs = true }
local MAX_RUNNING = 8
local HANG_LIMIT_MS = 60000

---@type table<integer, { file: string, tick: integer, applies?: boolean }>
local running = {}
local conform_supported = false

---@param bufnr integer
---@return conform.FormatOpts?
local function save_options(bufnr)
  local tooling_format_on_save = project.get_tooling_format_on_save(bufnr)
  if tooling_format_on_save == false then
    return nil
  end

  local editor_format_on_save = project.get_editor_format_on_save(bufnr)
  if tooling_format_on_save == nil and editor_format_on_save == false then
    return nil
  end

  -- C/C++ formatting stays opt-in through an explicit formatter.
  local disable_filetypes = { c = true, cpp = true }
  return {
    timeout_ms = tooling_format_on_save == 'before' and 3000 or 500,
    lsp_format = disable_filetypes[vim.bo[bufnr].filetype] and 'never' or 'fallback',
  }
end

---Formatting after the save writes the file again. Format before the write instead when that second
---write would fail or differ from the requested one. <afile> is the target of `:w other`.
---@param bufnr integer
---@return boolean
local function can_format_after_save(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  return conform_supported
    and slow_filetypes[vim.bo[bufnr].filetype]
    and project.get_tooling_format_on_save(bufnr) ~= 'before'
    and vim.tbl_count(running) < MAX_RUNNING
    and vim.fn.expand('<afile>:p') == name
    and vim.v.cmdarg == ''
    and (vim.fn.filewritable(name) == 1 or not vim.uv.fs_stat(name))
    and #conform.list_formatters(bufnr) > 0
end

---@param bufnr integer
---@return string
local function file_version(bufnr)
  local stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr))
  return stat and table.concat({ stat.ino, stat.size, stat.mtime.sec, stat.mtime.nsec }, ':') or ''
end

---Conform takes the partial output of a killed formatter for a result, but drops any result when
---changedtick has moved. An empty edit moves it, joined to the previous undo step where possible.
---@param bufnr integer
local function discard_result(bufnr)
  if vim.api.nvim_buf_is_loaded(bufnr) and not vim.bo[bufnr].modified then
    vim.api.nvim_buf_call(bufnr, function()
      pcall(vim.cmd.undojoin)
      vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, {})
    end)
    vim.bo[bufnr].modified = false
  end
end

---@param bufnr integer
---@return boolean stopped
local function stop_formatter(bufnr)
  local pid = vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].conform_pid
  -- Fails where `ps` is missing.
  local found, process = pcall(vim.api.nvim_get_proc, pid)
  if not found or not process or process.ppid ~= vim.uv.os_getpid() then
    return false
  end
  discard_result(bufnr)
  return vim.uv.kill(pid, 'sigkill') == 0
end

---@param bufnr integer
---@param problem string
local function warn_once(bufnr, problem)
  local message = 'A %s formatter %s after saving. See :ConformInfo'
  vim.notify_once(message:format(vim.bo[bufnr].filetype, problem), vim.log.levels.WARN)
end

---@param bufnr integer
---@param run table
local function limit_time(bufnr, run)
  vim.defer_fn(function()
    if running[bufnr] ~= run then
      return
    end
    if stop_formatter(bufnr) then
      warn_once(bufnr, 'took too long')
      limit_time(bufnr, run) -- The next formatter of the list starts now.
    else
      running[bufnr] = nil
    end
  end, HANG_LIMIT_MS)
end

conform.setup({
  notify_on_error = false,
  format_on_save = function(bufnr)
    local run = running[bufnr]
    if run and run.applies then
      return nil -- This is the second write.
    end
    -- Conform leaves this set when its second write fails, and then skips the buffer.
    vim.b[bufnr].conform_applying_formatting = nil
    if run then
      -- Conform kills the running formatter when this save starts another one.
      discard_result(bufnr)
      running[bufnr] = nil
    end
    return not can_format_after_save(bufnr) and save_options(bufnr) or nil
  end,
  format_after_save = function(bufnr)
    local run = running[bufnr]
    local options = not run and can_format_after_save(bufnr) and save_options(bufnr)
    if not options then
      return nil
    end

    run = { file = file_version(bufnr), tick = vim.api.nvim_buf_get_changedtick(bufnr) }
    running[bufnr] = run
    limit_time(bufnr, run)
    options.timeout_ms = 3000 -- Conform uses this only as the longest wait on exit.
    return options,
      function(err)
        if err and run.applies then
          if vim.bo[bufnr].modified then
            -- Another formatter of the list succeeded. Conform applied its output without writing it.
            pcall(vim.api.nvim_buf_call, bufnr, vim.cmd.update)
          end
          warn_once(bufnr, 'failed')
        end
        if running[bufnr] == run then
          running[bufnr] = nil
        end
      end
  end,
  formatters_by_ft = formatters_by_ft,
})

local group = vim.api.nvim_create_augroup('dotfiles-format-after-save', { clear = true })

vim.api.nvim_create_autocmd('User', {
  group = group,
  pattern = 'ConformFormatPost',
  desc = 'Keep a file that another program changed or deleted during formatting',
  callback = function()
    for bufnr, run in pairs(running) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        if file_version(bufnr) ~= run.file then
          discard_result(bufnr)
        end
        -- Conform applies and writes the result before the scheduled function runs.
        run.applies = vim.api.nvim_buf_get_changedtick(bufnr) == run.tick
        vim.schedule(function()
          run.applies = false
        end)
        if run.applies and not vim.b[bufnr].conform_pid then
          conform_supported = false -- A hanging formatter could not be stopped.
        end
      end
    end
  end,
})

-- Conform's own handler has already waited for the formatters. Stop those that are left, including
-- the next one of a list, so that Conform deletes its temporary files.
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  desc = 'Stop formatters that outlived the exit limit',
  callback = function()
    vim.wait(2000, function()
      for bufnr in pairs(running) do
        stop_formatter(bufnr)
      end
      return next(running) == nil
    end, 10)
  end,
})

-- A Conform update could end the undocumented event or stop dropping results. Try both on a scratch
-- buffer whose "file" has changed, and format every file before the write if they no longer work.
local scratch = vim.api.nvim_create_buf(false, true)
local probe = { file = 'changed', tick = 0 }
running[scratch] = probe
conform.formatters.probe = {
  format = function(_, _, _, callback)
    callback(nil, { 'applied' })
  end,
}
local ok = pcall(conform.format, { bufnr = scratch, async = true, formatters = { 'probe' } })
local text = vim.api.nvim_buf_get_lines(scratch, 0, -1, false)
conform_supported = ok and probe.applies == false and text[1] == ''
conform.formatters.probe = nil
running[scratch] = nil
vim.api.nvim_buf_delete(scratch, { force = true })
