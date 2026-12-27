local windows = require('utils.common').IS_WINDOWS
local shell = vim.fn.executable('pwsh') == 1 and 'pwsh' or 'powershell'
local mason = vim.env.MASON or vim.fs.joinpath(vim.fn.stdpath('data'), 'mason')

---@class dotfiles.lsp.PowerShell: dotfiles.lsp.Language
local M = {
  parsers = { 'powershell' },
  editor_services = {
    shell = shell,
    bundle_path = vim.fs.joinpath(mason, 'packages', 'powershell-editor-services'),
  },
}

if shell == 'powershell' and (not windows or vim.fn.executable(shell) == 0) then
  return M
end

M.tools = { 'powershell-editor-services' }
M.filetypes = { 'ps1' }

if windows and #vim.api.nvim_list_uis() == 0 then
  -- PSReadLine loops on redirected console streams. Use standard I/O instead.
  -- nvim-lspconfig's default session file is also powershell.nvim's pipe
  -- handshake. Give each client a temporary file so neither mode reads the other.
  local function start_stdio(dispatchers)
    local script = vim.fs.joinpath(
      M.editor_services.bundle_path,
      'PowerShellEditorServices/Start-EditorServices.ps1'
    )
    return vim.lsp.rpc.start({
      shell,
      '-NoLogo',
      '-NoProfile',
      '-File',
      script,
      '-Stdio',
      '-LogLevel',
      'Error',
      '-SessionDetailsPath',
      vim.fn.tempname(),
    }, dispatchers)
  end
  M.server_tools = { powershell_es = M.tools }
  M.servers = { powershell_es = { cmd = start_stdio } }
else
  M.on_ready = function(bufnr)
    require('powershell').initialize_or_attach(bufnr)
  end
end
return M
