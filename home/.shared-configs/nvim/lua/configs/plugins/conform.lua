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

---@type table<integer, string>
local queued = {} -- formatter to run after the write
local running = 0
---@type integer?
local writing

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
    and running < MAX_RUNNING
    and conform.format_lines ~= nil -- not part of Conform's documented API
    and saves_own_file(bufnr)
    and vim.v.cmdarg == ''
    and (vim.fn.filewritable(name) == 1 or not vim.uv.fs_stat(name))
    and #conform.list_formatters(bufnr) == 1
end

---@param bufnr integer
---@param problem string
local function warn(bufnr, problem)
  local message = 'The %s file was saved, but %s. See :ConformInfo'
  vim.notify_once(message:format(vim.bo[bufnr].filetype, problem), vim.log.levels.WARN)
end

---Replace the text through Conform, which keeps cursors, marks and folds, and write it.
---@param bufnr integer
---@param lines string[]
local function apply_and_write(bufnr, lines)
  conform.formatters.background_result = {
    format = function(_, _, _, callback)
      callback(nil, lines)
    end,
  }
  conform.format({
    bufnr = bufnr,
    formatters = { 'background_result' },
    -- Without a range Conform would use the selection of Visual mode.
    range = { start = { 1, 0 }, ['end'] = { vim.api.nvim_buf_line_count(bufnr), 0 } },
  })
  conform.formatters.background_result = nil

  writing = bufnr
  local ok = pcall(vim.api.nvim_buf_call, bufnr, vim.cmd.update)
  writing = nil
  if not ok then
    warn(bufnr, 'writing the formatted text failed')
  end
end

---@param bufnr integer
---@param formatter string
local function format_in_background(bufnr, formatter)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local saved = saved_state(bufnr)
  local options = { bufnr = bufnr, async = true, quiet = true }
  running = running + 1
  conform.format_lines({ formatter }, lines, options, function(err, output)
    running = running - 1
    if not vim.api.nvim_buf_is_loaded(bufnr) then
      return
    elseif err then
      warn(bufnr, 'formatting failed')
    elseif
      saved_state(bufnr) == saved
      and vim.deep_equal(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), lines)
      and not vim.deep_equal(output, lines)
    then
      apply_and_write(bufnr, output)
    end
  end)
end

conform.setup({
  notify_on_error = false,
  format_on_save = function(bufnr)
    queued[bufnr] = nil
    if writing == bufnr then
      return nil
    end

    local tooling_format_on_save = project.get_tooling_format_on_save(bufnr)
    if tooling_format_on_save == false then
      return nil
    end

    local editor_format_on_save = project.get_editor_format_on_save(bufnr)
    if tooling_format_on_save == nil and editor_format_on_save == false then
      return nil
    end

    if tooling_format_on_save ~= 'before' and can_format_after_save(bufnr) then
      queued[bufnr] = conform.list_formatters(bufnr)[1].name
      return nil
    end

    -- C/C++ formatting stays opt-in through an explicit formatter.
    local disable_filetypes = { c = true, cpp = true }
    return {
      timeout_ms = tooling_format_on_save == 'before' and 3000 or 500,
      lsp_format = disable_filetypes[vim.bo[bufnr].filetype] and 'never' or 'fallback',
    }
  end,
  formatters_by_ft = formatters_by_ft,
})

local group = vim.api.nvim_create_augroup('dotfiles-format-after-save', { clear = true })

vim.api.nvim_create_autocmd('BufWritePost', {
  group = group,
  desc = 'Format after the save',
  callback = function(args)
    -- When a save loads Conform, lazy.nvim replays BufWritePre without the target of `:w other`.
    local formatter = queued[args.buf]
    queued[args.buf] = nil
    if formatter and saves_own_file(args.buf) then
      format_in_background(args.buf, formatter)
    end
  end,
})

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  desc = 'Wait for background formatting',
  callback = function()
    vim.wait(3000, function()
      return running == 0
    end, 10)
  end,
})
