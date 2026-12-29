local M = {}

-- rustaceanvim passes the filename to root_dir, but only the Cargo root to settings.
-- Keep the initiating file's directory separate from the LSP workspace directory.
local origins = {}
local resolved = {}

local function key(root)
  local path = vim.fs.normalize(root, { expand_env = false })
  return vim.fn.has('win32') == 1 and path:lower() or path
end

---Keep Cargo discovery asynchronous on file open. The plugin's custom root_dir
---callback is synchronous, so hand it the result for this file exactly once.
---@param bufnr integer
function M.start(bufnr)
  local file = vim.api.nvim_buf_get_name(bufnr)
  local function launch(root)
    if
      not vim.api.nvim_buf_is_loaded(bufnr)
      or vim.api.nvim_buf_get_name(bufnr) ~= file
      or vim.bo[bufnr].filetype ~= 'rust'
      or vim.bo[bufnr].buftype ~= ''
    then
      return
    end
    resolved[file] = root or false
    require('rustaceanvim.lsp').start(bufnr)
    resolved[file] = nil
  end
  -- rustaceanvim skips the callback for missing paths. For an unsaved new file
  -- it can still discover the workspace from the containing directory.
  local path = vim.fs.dirname(file)
  if not vim.uv.fs_stat(path) then
    launch(nil)
    return
  end
  require('rustaceanvim.cargo').get_config_root_dir({}, path, launch)
end

---@param file string
---@param default fun(file: string): string?
function M.root_dir(file, default)
  local root = resolved[file]
  resolved[file] = nil
  if root == nil then
    root = default(file) -- Manual :RustAnalyzer start
  end
  local dir = vim.fs.dirname(file)
  local workspace = key(root or dir)
  -- Another member can reuse this client. Its settings must not replace those
  -- of the first member on :RustAnalyzer reloadSettings or :lsp restart.
  for _, client in ipairs(vim.lsp.get_clients({ name = 'rust-analyzer', _uninitialized = true })) do
    if client.root_dir and key(client.root_dir) == workspace then
      return root or nil
    end
  end
  origins[workspace] = dir
  return root or nil
end

---@param root string?
function M.settings_dir(root)
  return root and (origins[key(root)] or root)
end

return M
