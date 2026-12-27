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
---block, so the first save would stay unformatted. Start it while the user types and let it format
---the text once, which loads Prettier and the parser.
---
---A project's configuration, plugins and own Prettier are code. They must not run before the user
---saves, so this names a file outside the project and turns the configuration off.
---@param bufnr integer
local function warm_up(bufnr)
  local extension = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ':e')
  local formatters = require('configs.lsp').formatters[vim.bo[bufnr].filetype] or {}
  if
    vim.b[bufnr].prettierd_checked
    or vim.bo[bufnr].buftype ~= ''
    or extension == ''
    or not vim.tbl_contains(formatters, 'prettierd')
    or not formats_on_save(bufnr)
  then
    return
  end

  local command = vim.fn.exepath('prettierd')
  if command == '' then
    return -- Mason may still be installing it.
  end
  vim.b[bufnr].prettierd_checked = true
  local info = require('conform').get_formatter_info('prettierd', bufnr)
  local cwd = info.cwd or vim.fn.getcwd()
  if info.command ~= 'prettierd' or started[cwd] then
    return -- Conform found a prettierd in the project, or this directory has one running.
  end

  started[cwd] = pcall(vim.system, {
    command,
    '--no-config',
    '--ignore-path',
    vim.env.VIMRUNTIME .. '/no-prettierignore',
    vim.env.VIMRUNTIME .. '/warm-up.' .. extension,
  }, {
    cwd = cwd,
    stdin = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
  }) or nil
end

function M.setup()
  if vim.fn.has('win32') == 1 then
    return -- Mason installs a .cmd file, which vim.system cannot start.
  end
  vim.api.nvim_create_autocmd('InsertEnter', {
    group = vim.api.nvim_create_augroup('dotfiles-prettierd', { clear = true }),
    desc = 'Start prettierd before the first save',
    callback = function(args)
      warm_up(args.buf)
    end,
  })
end

return M
