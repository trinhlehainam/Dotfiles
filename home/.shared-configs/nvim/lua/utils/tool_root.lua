local M = {}

local DEPENDENCY_FIELDS = {
  'dependencies',
  'devDependencies',
  'peerDependencies',
  'optionalDependencies',
}

---Read manifests as JSON; a mention in scripts/descriptions is not a dependency.
---@param text string
---@param dependency string
---@return boolean found
---@return table? package Nil when the manifest is not a JSON object or array.
local function has_dependency(text, dependency)
  local ok, package = pcall(vim.json.decode, text)
  if not ok or type(package) ~= 'table' then
    return false
  end
  for _, field in ipairs(DEPENDENCY_FIELDS) do
    if type(package[field]) == 'table' and type(package[field][dependency]) == 'string' then
      return true, package
    end
  end
  return false, package
end

---Find an optional tool's project without walking outside its repository.
---@param bufnr integer
---@param markers string[]
---@param dependency? string
---@return string?
function M.find(bufnr, markers, dependency)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local dir = name ~= '' and vim.fs.dirname(name) or vim.fn.getcwd()
  -- Buffer paths can resolve symlinks even when the home directory retains its alias.
  local home = vim.fs.normalize(vim.uv.os_homedir())
  local resolved_home = vim.fs.normalize(vim.uv.fs_realpath(home) or home)
  while dir do
    for _, marker in ipairs(markers) do
      if vim.uv.fs_stat(vim.fs.joinpath(dir, marker)) then
        return dir
      end
    end
    if dependency then
      local file = io.open(vim.fs.joinpath(dir, 'package.json'), 'r')
      if file then
        local text = file:read('*a')
        file:close()
        if has_dependency(text, dependency) then
          return dir
        end
      end
    end
    if
      vim.uv.fs_stat(dir .. '/.git')
      or vim.uv.fs_stat(dir .. '/.jj')
      or dir == home
      or dir == resolved_home
    then
      break
    end
    local parent = vim.fs.dirname(dir)
    if parent == dir then
      break
    end
    dir = parent
  end
end

---@param path string
---@param name string
---@param on_done fun(found: boolean)
local function check_manifest(path, name, on_done)
  vim.uv.fs_stat(path, function(_, stat)
    if not stat or stat.type ~= 'file' then
      return on_done(false)
    end
    -- Decoding JSON runs on the editor thread. Let the tool decide for large manifests.
    if stat.size > 1024 * 1024 then
      return on_done(true)
    end
    vim.uv.fs_open(path, 'r', 0, function(_, fd)
      if not fd then
        return on_done(false)
      end
      vim.uv.fs_read(fd, stat.size, 0, function(_, text)
        vim.uv.fs_close(fd, function()
          local dependency, package = has_dependency(text or '', name)
          on_done(dependency or (package ~= nil and package[name] ~= nil))
        end)
      end)
    end)
  end)
end

---Check whether a tool that searches up to the filesystem root is configured for a file.
---The lookup stays off the main loop because each directory can take milliseconds on a slow
---filesystem. Nothing is cached, so a config added by another program counts at once.
---@param path string Absolute file path.
---@param markers string[]
---@param name string Dependency or top-level key in package.json.
---@param on_done fun(configured: boolean) Runs on the main loop.
function M.is_configured(path, markers, name, on_done)
  -- List parents first: Neovim's path functions are not all safe in luv callbacks.
  local dirs = vim.iter(vim.fs.parents(path)):totable()

  local function visit(index)
    local pending, found = #markers + 1, false
    local function finish(match)
      found = found or match
      pending = pending - 1
      if pending > 0 then
        return
      end
      if found or index == #dirs then
        return vim.schedule(function()
          on_done(found)
        end)
      end
      visit(index + 1)
    end

    -- vim.fs.joinpath would drop a leading slash from Windows network paths.
    local prefix = dirs[index]:gsub('/$', '') .. '/'
    for _, marker in ipairs(markers) do
      vim.uv.fs_stat(prefix .. marker, function(_, stat)
        finish(stat ~= nil)
      end)
    end
    check_manifest(prefix .. 'package.json', name, finish)
  end
  visit(1)
end

return M
