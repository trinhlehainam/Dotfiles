local M = {}

---@type table<string, true>
local started = {}

---@param bufnr integer
---@return boolean
local function formats_on_save(bufnr)
  local project = require('configs.project')
  local tooling = project.get_tooling_format_on_save(bufnr)
  if tooling ~= nil then
    return tooling ~= false
  end
  return project.get_editor_format_on_save(bufnr) ~= false
end

---prettierd keeps one background process per directory. Starting it takes longer than a save may
---block, so the first save would stay unformatted. Format the buffer once while the user types and
---ignore the result. This also loads Prettier, its configuration and the parser.
---@param bufnr integer
local function warm_up(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local formatters = require('configs.lsp').formatters[vim.bo[bufnr].filetype] or {}
  if
    vim.b[bufnr].prettierd_checked
    or vim.bo[bufnr].buftype ~= ''
    or name == ''
    or not vim.tbl_contains(formatters, 'prettierd')
    or not formats_on_save(bufnr)
  then
    return
  end

  local info = require('conform').get_formatter_info('prettierd', bufnr)
  if not info.available then
    return -- Mason may still be installing it.
  end
  vim.b[bufnr].prettierd_checked = true
  local cwd = info.cwd or vim.fn.getcwd()
  if started[cwd] then
    return
  end
  started[cwd] = true
  vim.system({ vim.fn.exepath(info.command), name }, {
    cwd = cwd,
    stdin = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
  })
end

function M.setup()
  vim.api.nvim_create_autocmd('InsertEnter', {
    group = vim.api.nvim_create_augroup('dotfiles-prettierd', { clear = true }),
    desc = 'Start prettierd before the first save',
    callback = function(args)
      warm_up(args.buf)
    end,
  })
end

return M
