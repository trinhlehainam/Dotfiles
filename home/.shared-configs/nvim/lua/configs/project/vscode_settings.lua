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

---Names of servers that get the project settings through start_settings().
---@type table<string, true>
local merged_at_start = {}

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

---@param root string
---@param name string
---@param settings table
---@param lists 'append'|'replace' What happens to a list that both sides have
---@return table
local function merge_lsp_settings(root, name, settings, lists)
  -- Direct callers of vim.lsp.start() can share config tables across clients.
  -- codesettings merges in place, so give it a private copy of the settings.
  local config = { settings = vim.deepcopy(settings) }
  local previous_root = client_root
  client_root = root
  local ok, err = pcall(function()
    require('codesettings')
      .loader()
      :root_dir(root)
      :merge_lists(lists)
      :with_local_settings(name, config)
  end)
  client_root = previous_root
  if not ok then
    error(err, 0)
  end
  -- rustaceanvim reads server.path before launching the client. Keep the
  -- editor's executable choice even when the first file is in a Cargo member.
  if name == 'rust-analyzer' then
    local server = vim.tbl_get(config.settings, name, 'server')
    if type(server) == 'table' then
      server.path = vim.tbl_get(settings, name, 'server', 'path')
    end
  end
  return config.settings
end

---Resolve settings from the initiating file's directory, up to the repository boundary.
---A list in the project replaces the server default.
---@param root string?
---@param name string
---@param settings table
---@return table
function M.start_settings(root, name, settings)
  merged_at_start[name] = true
  local project = root and vim.fs.root(root, { { '.vscode', '.git', '.jj' } })
  if project and vim.uv.fs_stat(vim.fs.joinpath(project, VSCODE_SETTINGS)) then
    return merge_lsp_settings(project, name, settings, 'replace')
  end
  return settings
end

-- A repository may configure diagnostics and hints. Only the user can choose the
-- TypeScript server, Node executable and plugins that run when a buffer opens.
local function keep_typescript_tools(settings, defaults)
  local function restore(key, ...)
    local section = vim.tbl_get(settings, ...)
    if type(section) == 'table' then
      local original = vim.tbl_get(defaults, ...) or {}
      section[key] = original[key]
    end
  end
  restore('autoUseWorkspaceTsdk', 'vtsls')
  restore('globalTsdk', 'vtsls', 'typescript')
  restore('globalPlugins', 'vtsls', 'tsserver')
  restore('tsdk', 'typescript')
  restore('nodePath', 'typescript', 'tsserver')
  restore('pluginPaths', 'typescript', 'tsserver')
end

---@param client vim.lsp.Client
function M.apply_lsp_settings(client)
  -- codesettings appends to lists, so merging again would repeat their entries.
  if merged_at_start[client.name] then
    return
  end

  local root = client.root_dir
  local folder = client.workspace_folders and client.workspace_folders[1]
  if not root and folder and vim.startswith(folder.uri, 'file:') then
    root = vim.uri_to_fname(folder.uri)
  end
  if not root or root == '' or not vim.uv.fs_stat(vim.fs.joinpath(root, VSCODE_SETTINGS)) then
    return
  end

  local defaults = client.config.settings or client.settings
  local settings = merge_lsp_settings(root, client.name, defaults, 'append')
  if client.name == 'vtsls' then
    keep_typescript_tools(settings, defaults)
  end
  if not vim.deep_equal(client.settings, settings) then
    -- codesettings integrations merge into client.config.settings and push that
    -- table whenever a buffer attaches, so it must hold the project values too.
    started_settings[client.id] = { config = client.config, settings = client.config.settings }
    client.config.settings = settings
    client.settings = settings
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
