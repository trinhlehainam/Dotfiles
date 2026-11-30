local log = require('utils.log')
local project_json = require('configs.project.json')

local M = {}

local TITLE = 'project-settings'
local VSCODE_SETTINGS = '.vscode/settings.json'

---@type table<string, table>
local settings_cache = {}
local warned_missing_codesettings = false
local client_root

---Settings each running client was started with, keyed by client id.
---@type table<integer, { config: vim.lsp.ClientConfig, settings: table? }>
local started_settings = {}

---@return table|nil
local function load_jsonc()
  local ok, jsonc = pcall(require, 'codesettings.json.jsonc')
  if not ok then
    return nil
  end

  return jsonc
end

---@param root string
---@return table
local function load_settings(root)
  if settings_cache[root] ~= nil then
    return settings_cache[root]
  end

  local path = root .. '/' .. VSCODE_SETTINGS
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' then
    settings_cache[root] = {}
    return settings_cache[root]
  end

  local raw = project_json.read_text_file(path)
  if raw == nil then
    log.warn(('Could not read %s'):format(path), TITLE)
    settings_cache[root] = {}
    return settings_cache[root]
  end

  local jsonc = load_jsonc()
  if not jsonc then
    if not warned_missing_codesettings then
      warned_missing_codesettings = true
      log.warn(
        ('codesettings.nvim is unavailable; %s project settings will be ignored'):format(
          VSCODE_SETTINGS
        ),
        TITLE
      )
    end
    settings_cache[root] = {}
    return settings_cache[root]
  end

  -- Keep literal association globs and top-level language selectors intact.
  -- codesettings.util.json_decode also expands bracketed keys recursively.
  local ok_settings, settings = pcall(jsonc.decode_jsonc, raw)

  if not ok_settings then
    log.warn(('Invalid JSON in %s: %s'):format(path, tostring(settings)), TITLE)
    settings_cache[root] = {}
    return settings_cache[root]
  end

  settings_cache[root] = type(settings) == 'table' and settings or {}
  return settings_cache[root]
end

---@param root string
---@return table
function M.read(root)
  if type(root) ~= 'string' or root == '' then
    return {}
  end

  return vim.deepcopy(load_settings(root))
end

---codesettings also queries its configured root while expanding workspace variables
---and relative JSON schema URLs, even when the loader receives an explicit root.
function M.root_dir()
  return client_root or project_json.find_root(0)
end

---@param client vim.lsp.Client
function M.apply_lsp_settings(client)
  local root = client.root_dir
  local folder = client.workspace_folders and client.workspace_folders[1]
  if not root and folder and vim.startswith(folder.uri, 'file:') then
    root = vim.uri_to_fname(folder.uri)
  end
  if not root or root == '' or not vim.uv.fs_stat(vim.fs.joinpath(root, VSCODE_SETTINGS)) then
    return
  end

  -- Direct callers of vim.lsp.start() can share config tables across clients.
  -- codesettings merges in place, so give it a private copy of the settings.
  local config = { settings = vim.deepcopy(client.config.settings or client.settings) }
  local previous_root = client_root
  client_root = root
  local ok, err = pcall(function()
    require('codesettings').loader():root_dir(root):with_local_settings(client.name, config)
  end)
  client_root = previous_root
  if not ok then
    error(err, 0)
  end
  if not vim.deep_equal(client.settings, config.settings) then
    -- codesettings integrations merge into client.config.settings and push that
    -- table whenever a buffer attaches, so it must hold the project values too.
    started_settings[client.id] = { config = client.config, settings = client.config.settings }
    client.config.settings = config.settings
    client.settings = config.settings
    client:notify('workspace/didChangeConfiguration', { settings = client.settings })
  end
end

---Neovim reuses client.config on :lsp restart. Hand back the settings the client
---was started with, so the next start reads the project file afresh.
---@param _code integer
---@param _signal integer
---@param client_id integer
function M.restore_lsp_settings(_code, _signal, client_id)
  local started = started_settings[client_id]
  if started then
    started_settings[client_id] = nil
    started.config.settings = started.settings
  end
end

---@param root? string
function M.invalidate(root)
  if not root then
    settings_cache = {}
    return
  end

  settings_cache[root] = nil
end

return M
