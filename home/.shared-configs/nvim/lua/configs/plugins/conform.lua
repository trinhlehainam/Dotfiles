local common = require('utils.common')
local project = require('configs.project')
local formatters_by_ft = vim.deepcopy(require('configs.lsp').formatters)
if common.IS_WINDOWS then
  local names = {}
  for _, formatters in pairs(formatters_by_ft) do
    names = common.merge_unique_strings(names, formatters)
  end
  require('utils.windows_command').setup_formatters(names)
end

local base_star_formatters = vim.deepcopy(formatters_by_ft['*'] or {})
formatters_by_ft['*'] = function(bufnr)
  return common.merge_unique_strings(base_star_formatters, project.get_project_formatters(bufnr))
end

require('conform').setup({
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
    -- csharpier and blade-formatter often need more than half a second to start.
    local slow_filetypes = { cs = true, blade = true }
    return {
      timeout_ms = slow_filetypes[filetype] and 3000 or 500,
      lsp_format = disable_filetypes[filetype] and 'never' or 'fallback',
    }
  end,
  formatters_by_ft = formatters_by_ft,
})
