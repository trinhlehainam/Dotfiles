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

---@type table<integer, conform.FormatOpts>
local queued = {}
---@type table<integer, { file: string, tick: integer, applies?: boolean, wrote?: boolean }>
local running = {}
local writing = false

---@param bufnr integer
---@return string
local function file_version(bufnr)
  local stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr))
  return stat and table.concat({ stat.ino, stat.size, stat.mtime.sec, stat.mtime.nsec }, ':') or ''
end

---@param bufnr integer
---@return boolean
local function saves_own_file(bufnr)
  -- On Windows only one of the two has backslashes.
  local function path(name)
    return vim.fs.normalize(name, { expand_env = false })
  end
  return path(vim.fn.expand('<afile>:p')) == path(vim.api.nvim_buf_get_name(bufnr))
end

---Formatting after the save writes the file again. Format before the write instead when that second
---write would fail or differ from the requested one.
---@param bufnr integer
---@return boolean
local function can_format_after_save(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  return slow_filetypes[vim.bo[bufnr].filetype]
    and vim.tbl_count(running) < MAX_RUNNING
    and saves_own_file(bufnr)
    and vim.v.cmdarg == ''
    and (vim.fn.filewritable(name) == 1 or not vim.uv.fs_stat(name))
    and #conform.list_formatters(bufnr) > 0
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

conform.setup({
  notify_on_error = false,
  format_on_save = function(bufnr)
    queued[bufnr] = nil
    if writing then
      return nil
    end
    local run = running[bufnr]
    if vim.b[bufnr].conform_applying_formatting then
      if run and not run.wrote then
        run.wrote = true -- Conform's second write. Each run has only one.
        return nil
      end
      -- That write failed and left this set, so Conform would skip every later save.
      vim.b[bufnr].conform_applying_formatting = nil
    end
    if run then
      -- Conform kills the running formatter when this save starts another one.
      discard_result(bufnr)
      running[bufnr] = nil
    end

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
    local options = {
      timeout_ms = tooling_format_on_save == 'before' and 3000 or 500,
      lsp_format = disable_filetypes[vim.bo[bufnr].filetype] and 'never' or 'fallback',
    }
    if tooling_format_on_save ~= 'before' and can_format_after_save(bufnr) then
      queued[bufnr] = options
      return nil
    end
    return options
  end,
  format_after_save = function(bufnr)
    local options = queued[bufnr]
    queued[bufnr] = nil
    -- When a save loads Conform, lazy.nvim replays BufWritePre without the target of `:w other`.
    if not options or not saves_own_file(bufnr) then
      return nil
    end

    local run = { file = file_version(bufnr), tick = vim.api.nvim_buf_get_changedtick(bufnr) }
    running[bufnr] = run
    -- Conform waits this long on exit and has no limit while Neovim is open.
    options.timeout_ms = 3000
    return options,
      function(err)
        if running[bufnr] ~= run then
          return -- A newer save replaced this run.
        end
        running[bufnr] = nil
        if not err or not run.applies then
          return
        end
        if vim.bo[bufnr].modified then
          -- Another formatter of the list succeeded. Conform applied its output without writing it.
          writing = true
          pcall(vim.api.nvim_buf_call, bufnr, vim.cmd.update)
          writing = false
        end
        vim.notify_once(
          ('A %s formatter failed after saving. See :ConformInfo'):format(vim.bo[bufnr].filetype),
          vim.log.levels.WARN
        )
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
        run.applies = vim.api.nvim_buf_get_changedtick(bufnr) == run.tick
      else
        run.applies = false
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
    vim.wait(500, function()
      for bufnr in pairs(running) do
        local pid = vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].conform_pid
        local process = pid and vim.api.nvim_get_proc(pid)
        if process and process.ppid == vim.uv.os_getpid() then
          discard_result(bufnr)
          vim.uv.kill(pid, 'sigkill')
        end
      end
      return next(running) == nil
    end, 10)
  end,
})
