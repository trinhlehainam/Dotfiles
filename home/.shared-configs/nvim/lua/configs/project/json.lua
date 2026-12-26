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

-- Reaching the limit empties the cache, so long sessions cannot grow it forever.
local MAX_CACHED_ROOTS = 1024
---Roots by absolute path; false records that no marker was found. Caching stays
---off until setup() registers the events that clear it.
---@type table<string, string|false>|nil
local root_cache
local root_count = 0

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

local function clear_roots()
  if root_cache then
    root_cache = {}
    root_count = 0
  end
end

---@param path string
---@param find fun(path: string): string|nil
---@return string|nil
local function cached_root(path, find)
  local root = root_cache[path]
  if root == nil then
    root = find(path) or false
    if root_count >= MAX_CACHED_ROOTS then
      clear_roots()
    end
    root_cache[path] = root
    root_count = root_count + 1
  end
  return root or nil
end

---@param path string
---@return string|nil
local function walk(path)
  return vim.fs.root(path, ROOT_MARKERS)
end

---Files in one directory share its walk. A directory can be a root itself.
---@param path string
---@return string|nil
local function find_uncached(path)
  local stat = vim.uv.fs_stat(path)
  if stat and stat.type == 'directory' then
    return walk(path)
  end
  return cached_root(vim.fs.dirname(path), walk)
end

---@param path string
---@return string|nil
function M.find_root_for_path(path)
  if type(path) ~= 'string' or path == '' then
    return nil
  end

  -- vim.fs.root resolves URLs itself, often from the current directory. Drive
  -- letters are a single character, so they do not look like a scheme here.
  if not root_cache or path:match('^%a[%w+.-]+:') then
    return walk(path)
  end

  return cached_root(vim.fs.abspath(path), find_uncached)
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
  clear_roots()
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

---Cache roots, and forget them whenever markers may have changed.
---@param group integer
function M.setup(group)
  root_cache = {}
  root_count = 0

  -- Other programs run while Neovim is unfocused, suspended or in a shell.
  vim.api.nvim_create_autocmd(
    { 'FocusGained', 'VimResume', 'ShellCmdPost', 'ShellFilterPost', 'TermClose' },
    { group = group, callback = clear_roots }
  )
  -- File explorers, Git interfaces and terminals use special buffers.
  vim.api.nvim_create_autocmd('BufLeave', {
    group = group,
    callback = function(args)
      if vim.bo[args.buf].buftype ~= '' then
        clear_roots()
      end
    end,
  })
  -- Writing a settings file can create its marker directory.
  vim.api.nvim_create_autocmd({ 'BufWritePost', 'FileWritePost' }, {
    group = group,
    callback = function(args)
      local path = vim.fs.normalize(args.match):lower() .. '/'
      for _, marker in ipairs(ROOT_MARKERS[1]) do
        if path:find('/' .. marker .. '/', 1, true) then
          clear_roots()
          return
        end
      end
    end,
  })
end

return M
