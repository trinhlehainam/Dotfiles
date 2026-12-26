local common = require('utils.common')
local conform = require('conform')
local log = require('utils.log')
local project = require('configs.project')
local formatters_by_ft = vim.deepcopy(require('configs.lsp').formatters)

local base_star_formatters = vim.deepcopy(formatters_by_ft['*'] or {})
formatters_by_ft['*'] = function(bufnr)
  return common.merge_unique_strings(base_star_formatters, project.get_project_formatters(bufnr))
end

-- These filetypes use formatters that start PHP, Node.js or .NET for every run. That often takes
-- longer than SAVE_LIMIT_MS, so they run after the write instead of blocking it.
local slow_filetypes = { php = true, blade = true, cs = true }
local SAVE_LIMIT_MS = 500
local BACKGROUND_LIMIT_MS = 30000
local EXIT_LIMIT_MS = 3000
-- :wa can save many files at once, and each formatter process may use 100 MB.
local MAX_RUNNING = 8

---@class dotfiles.BackgroundFormat
---@field stat? uv.fs_stat.result File as written by the save
---@field timer uv.uv_timer_t

---@type table<integer, conform.FormatOpts>
local queued = {}
---@type table<integer, dotfiles.BackgroundFormat>
local running = {}
local reported = {}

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
    timeout_ms = SAVE_LIMIT_MS,
    lsp_format = disable_filetypes[vim.bo[bufnr].filetype] and 'never' or 'fallback',
  }
end

---Formatting after the save writes the buffer to its own file a second time. Keep formatting
---before the write when that second write would fail or differ from the one requested, or when too
---many formatters run already.
---@param bufnr integer
---@return boolean
local function can_format_after_save(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  return slow_filetypes[vim.bo[bufnr].filetype]
    and vim.tbl_count(running) < MAX_RUNNING
    and vim.fn.expand('<afile>:p') == name
    and vim.v.cmdarg == ''
    and (vim.fn.filewritable(name) == 1 or not vim.uv.fs_stat(name))
    and #conform.list_formatters(bufnr) > 0
end

---Conform drops a background result when changedtick has moved since the save. An empty edit moves
---it without adding an undo step or touching the text, cursor or marks.
---@param bufnr integer
local function discard_result(bufnr)
  if vim.api.nvim_buf_is_loaded(bufnr) and not vim.bo[bufnr].modified then
    vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, {})
    vim.bo[bufnr].modified = false
  end
end

---@param bufnr integer
local function stop_formatter(bufnr)
  local pid = vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].conform_pid
  if pid then
    -- Conform takes a killed process for a successful one, so its partial output must be dropped.
    discard_result(bufnr)
    vim.uv.kill(pid, 'sigkill')
  end
end

---@param bufnr integer
---@return boolean
local function has_syntax_error(bufnr)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
  return ok and parser ~= nil and parser:parse()[1]:root():has_error()
end

---@param message string
local function report_once(message)
  if not reported[message] then
    reported[message] = true
    log.warn(message .. ' The file was saved unformatted. See :ConformInfo', 'format-on-save')
  end
end

---@param bufnr integer
---@param run dotfiles.BackgroundFormat
---@param err? string
local function finish_background_format(bufnr, run, err)
  run.timer:close()
  if running[bufnr] == run then
    running[bufnr] = nil
  end

  local failed = err and err:match("^Formatter '(.-)' error")
  if not failed or not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  if vim.bo[bufnr].modified then
    -- Conform applies the output of the other formatters but only writes it when all succeed.
    vim.api.nvim_buf_call(bufnr, function()
      vim.b[bufnr].conform_applying_formatting = true
      vim.cmd.update()
      vim.b[bufnr].conform_applying_formatting = false
    end)
  end
  if not has_syntax_error(bufnr) then
    report_once(("Formatter '%s' failed."):format(failed))
  end
end

conform.setup({
  notify_on_error = false,
  format_on_save = function(bufnr)
    local options = save_options(bufnr)
    queued[bufnr] = nil
    if options and can_format_after_save(bufnr) then
      queued[bufnr] = options
      return nil
    end
    return options
  end,
  format_after_save = function(bufnr)
    local options = queued[bufnr]
    queued[bufnr] = nil
    if not options then
      return nil
    end

    if running[bufnr] then
      -- Conform kills the previous formatter of this buffer. See stop_formatter.
      discard_result(bufnr)
    end
    local run = {
      stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr)),
      timer = assert(vim.uv.new_timer()),
    }
    running[bufnr] = run
    run.timer:start(
      BACKGROUND_LIMIT_MS,
      0,
      vim.schedule_wrap(function()
        if running[bufnr] == run then
          stop_formatter(bufnr)
          report_once('A formatter timed out.')
        end
      end)
    )
    -- Conform ignores this limit while Neovim is open and waits this long when it exits.
    options.timeout_ms = EXIT_LIMIT_MS
    return options, function(err)
      finish_background_format(bufnr, run, err)
    end
  end,
  formatters_by_ft = formatters_by_ft,
})

local group = vim.api.nvim_create_augroup('dotfiles-background-format', { clear = true })

vim.api.nvim_create_autocmd('User', {
  group = group,
  pattern = 'ConformFormatPost',
  desc = 'Keep a file that another program changed or deleted during formatting',
  callback = function()
    for bufnr, run in pairs(running) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        local stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr))
        if
          not (stat and run.stat)
          or stat.ino ~= run.stat.ino
          or stat.size ~= run.stat.size
          or not vim.deep_equal(stat.mtime, run.stat.mtime)
        then
          discard_result(bufnr)
        end
      end
    end
  end,
})

-- Runs after Conform's own exit handler, which has already waited EXIT_LIMIT_MS.
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  desc = 'Stop formatters that outlived the exit limit',
  callback = function()
    for bufnr in pairs(running) do
      stop_formatter(bufnr)
    end
    -- Let Conform delete its temporary files.
    vim.wait(200, function()
      return next(running) == nil
    end, 10)
  end,
})
