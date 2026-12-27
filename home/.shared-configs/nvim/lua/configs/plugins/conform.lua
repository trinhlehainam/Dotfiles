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

-- Linux types of local file systems, from statfs(2). On slower ones, such as Windows drives in WSL,
-- the second write can hit a file that Git replaces at that moment.
local LOCAL_FILE_SYSTEMS = {
  [0xEF53] = 'ext2, ext3, ext4',
  [0x9123683E] = 'btrfs',
  [0x58465342] = 'xfs',
  [0x2FC12FC1] = 'zfs',
  [0xF2F52010] = 'f2fs',
  [0x01021994] = 'tmpfs',
}

---@type table<integer, conform.FormatOpts>
local queued = {}
---@type table<integer, { saved: string, tick: integer, wrote?: boolean }>
local running = {}

---Describe the file on disk and the options that decide how the buffer is written to it.
---@param bufnr integer
---@return string
local function saved_state(bufnr)
  local stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr)) or {}
  local options = vim.bo[bufnr]
  return vim.inspect({
    { stat.ino, stat.size, stat.mtime },
    { options.fileencoding, options.fileformat, options.bomb },
    { options.binary, options.endofline, options.fixendofline },
  })
end

---@param bufnr integer
---@return boolean
local function saves_own_file(bufnr)
  return vim.fn.expand('<afile>:p') == vim.api.nvim_buf_get_name(bufnr)
end

---Formatting after the save writes the file again. Format before the write instead when that second
---write would fail or differ from the requested one, or when it is not known to be safe.
---@param bufnr integer
---@return boolean
local function can_format_after_save(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local file_system = vim.uv.fs_statfs(name) or vim.uv.fs_statfs(vim.fs.dirname(name))
  return slow_filetypes[vim.bo[bufnr].filetype]
    and file_system ~= nil
    and LOCAL_FILE_SYSTEMS[file_system.type] ~= nil
    and vim.tbl_count(running) < MAX_RUNNING
    and saves_own_file(bufnr)
    and vim.v.cmdarg == ''
    and (vim.fn.filewritable(name) == 1 or not vim.uv.fs_stat(name))
    and #conform.list_formatters(bufnr) == 1
end

---Conform takes the partial output of a killed formatter for a result, but drops any result when
---changedtick has moved. An empty edit moves it, joined to the previous undo step where possible.
---@param bufnr integer
local function discard_result(bufnr)
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  if tick ~= running[bufnr].tick and tick ~= -1 then -- Neovim sets it to -1 on exit.
    return
  end
  local modified = vim.bo[bufnr].modified
  vim.api.nvim_buf_call(bufnr, function()
    pcall(vim.cmd.undojoin)
    vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, {})
  end)
  vim.bo[bufnr].modified = modified
end

conform.setup({
  notify_on_error = false,
  format_on_save = function(bufnr)
    queued[bufnr] = nil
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

    local run = { saved = saved_state(bufnr), tick = vim.api.nvim_buf_get_changedtick(bufnr) }
    running[bufnr] = run
    -- Conform waits this long on exit and has no limit while Neovim is open.
    options.timeout_ms = 3000
    return options,
      function(err)
        if running[bufnr] ~= run then
          return -- A newer save replaced this run.
        end
        running[bufnr] = nil
        -- A moved changedtick means that Conform dropped the result, which is not a failure.
        if
          err
          and vim.api.nvim_buf_is_loaded(bufnr)
          and vim.api.nvim_buf_get_changedtick(bufnr) == run.tick
        then
          vim.notify_once(
            ('The %s formatter failed after saving. See :ConformInfo'):format(
              vim.bo[bufnr].filetype
            ),
            vim.log.levels.WARN
          )
        end
      end
  end,
  formatters_by_ft = formatters_by_ft,
})

local group = vim.api.nvim_create_augroup('dotfiles-format-after-save', { clear = true })

vim.api.nvim_create_autocmd('User', {
  group = group,
  pattern = 'ConformFormatPost',
  desc = 'Drop the result if the file or its encoding changed during formatting',
  callback = function()
    for bufnr, run in pairs(running) do
      if vim.api.nvim_buf_is_loaded(bufnr) and saved_state(bufnr) ~= run.saved then
        discard_result(bufnr)
      end
    end
  end,
})

-- Conform's own handler has already waited for the formatters. Stop those that are left, so that
-- Conform deletes their temporary files.
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  desc = 'Stop formatters that outlived the exit limit',
  callback = function()
    for bufnr in pairs(running) do
      local pid = vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].conform_pid
      local process = pid and vim.api.nvim_get_proc(pid)
      if process and process.ppid == vim.uv.os_getpid() then
        discard_result(bufnr)
        vim.uv.kill(pid, 'sigkill')
      end
    end
    vim.wait(500, function()
      return next(running) == nil
    end, 10)
  end,
})
