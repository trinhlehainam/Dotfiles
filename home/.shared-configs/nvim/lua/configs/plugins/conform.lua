local common = require('utils.common')
local project = require('configs.project')
local formatters_by_ft = vim.deepcopy(require('configs.lsp').formatters)

-- Allow time for a cold prettierd daemon on Windows and for slower CLI tools.
local slow_filetypes = { cs = true, blade = true }
local formatters
if common.IS_WINDOWS then
  formatters = require('utils.windows_command').formatters(vim.fn.stdpath('data') .. '/mason')
  for ft, names in pairs(formatters_by_ft) do
    if vim.list_contains(names, 'prettierd') then
      slow_filetypes[ft] = true
    end
  end
end

local base_star_formatters = vim.deepcopy(formatters_by_ft['*'] or {})
formatters_by_ft['*'] = function(bufnr)
  return common.merge_unique_strings(base_star_formatters, project.get_project_formatters(bufnr))
end

require('conform').setup({
  formatters = formatters,
  format_on_save = function(bufnr)
    local tooling_format_on_save = project.get_tooling_format_on_save(bufnr)
    if tooling_format_on_save == false then
      return nil
    end

    local editor_format_on_save = project.get_editor_format_on_save(bufnr)
    if tooling_format_on_save == nil and editor_format_on_save == false then
      return nil
    end

    local filetype = vim.bo[bufnr].filetype
    -- C/C++ and shell formatting stay opt-in through an explicit formatter.
    local disable_filetypes = { c = true, cpp = true, sh = true, bash = true }
    return {
      timeout_ms = slow_filetypes[filetype] and 3000 or 500,
      lsp_format = disable_filetypes[filetype] and 'never' or 'fallback',
    }
  end,
  formatters_by_ft = formatters_by_ft,
})
