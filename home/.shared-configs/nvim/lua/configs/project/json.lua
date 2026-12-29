local buffer_utils = require('utils.buffer')
local log = require('utils.log')

local M = {}

-- Shared reader for project-local JSON files. Root detection walks upward from
-- a file or directory until it finds a project marker, then JSON payloads are
-- cached per `<root, relpath>` to avoid repeated disk reads during buffer events.

local TITLE = 'project-json'
local ROOT_MARKERS = { { '.git', '.jj', '.nvim', '.vscode' } }

---@type table<string, table>
local json_cache = {}

-- One open or save looks up the same root several times, and each walk can block
-- for tens of milliseconds on a slow filesystem. Trust results only briefly,
-- because other programs can add or remove markers without Neovim noticing.
local ROOT_LIFETIME_NS = 1e9
---Roots by absolute path; false records that no marker was found.
---@type table<string, string|false>
local roots = {}
---@type number|nil
local roots_expire

---@param root string
---@param relpath string
---@return string
local function cache_key(root, relpath)
  return root .. '\0' .. relpath
end

---@param path string
---@return string|nil
function M.read_text_file(path)
  local file = io.open(path, 'r')
  if not file then
    return nil
  end

  local data = file:read('*a')
  file:close()
  return data
end

function M.forget_roots()
  roots = {}
  roots_expire = nil
end

---@param path string
---@return string|nil
function M.find_root_for_path(path)
  if type(path) ~= 'string' or path == '' then
    return nil
  end

  -- vim.fs.root resolves URLs itself, often from the current directory. Drive
  -- letters are a single character, so they do not look like a scheme here.
  if path:match('^%a[%w+.-]+:') then
    return vim.fs.root(path, ROOT_MARKERS)
  end

  if roots_expire and vim.uv.hrtime() >= roots_expire then
    M.forget_roots()
  end

  path = vim.fs.abspath(path)
  if roots[path] == nil then
    -- Files in one directory share its walk. A directory can be a root itself.
    local stat = vim.uv.fs_stat(path)
    local dir = stat and stat.type == 'directory' and path or vim.fs.dirname(path)
    if roots[dir] == nil then
      roots[dir] = vim.fs.root(dir, ROOT_MARKERS) or false
      -- Count from the end of the first walk, however long it took.
      roots_expire = roots_expire or vim.uv.hrtime() + ROOT_LIFETIME_NS
    end
    roots[path] = roots[dir]
  end
  return roots[path] or nil
end

---@param path string
---@return table
local function decode_json_file(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' then
    return {}
  end

  local raw = M.read_text_file(path)
  if raw == nil then
    log.warn(('Could not read %s'):format(path), TITLE)
    return {}
  end

  local ok, decoded = pcall(vim.json.decode, raw)
  if not ok then
    log.warn(('Invalid JSON in %s: %s'):format(path, tostring(decoded)), TITLE)
    return {}
  end

  if type(decoded) ~= 'table' or vim.islist(decoded) then
    log.warn(('Expected JSON object in %s'):format(path), TITLE)
    return {}
  end

  return decoded
end

---@param bufnr? integer
---@return string|nil
function M.find_root(bufnr)
  bufnr = bufnr or 0

  local name = buffer_utils.name(bufnr)
  if name ~= '' then
    return M.find_root_for_path(name)
  end

  return M.find_root_for_path(vim.uv.cwd() or vim.fn.getcwd())
end

---@param root string
---@param relpath string
---@return table
function M.read_json(root, relpath)
  local key = cache_key(root, relpath)
  if json_cache[key] == nil then
    json_cache[key] = decode_json_file(root .. '/' .. relpath)
  end

  return vim.deepcopy(json_cache[key])
end

---@param root? string
function M.invalidate(root)
  M.forget_roots()
  if not root then
    json_cache = {}
    return
  end

  local prefix = root .. '\0'
  for key in pairs(json_cache) do
    if key:sub(1, #prefix) == prefix then
      json_cache[key] = nil
    end
  end
end

return M
