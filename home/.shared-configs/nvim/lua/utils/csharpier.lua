local M = {}

-- Tool manifests are a few hundred bytes long.
local MAX_MANIFEST_SIZE = 1024 * 1024

---Whether a manifest could offer CSharpier. Only a certain "no" is false. A pipe, a device or a huge
---file is never opened, because reading it could block the editor.
---@param path string
---@return boolean
local function may_offer_csharpier(path)
  local stat, _, code = vim.uv.fs_stat(path)
  if not stat then
    return code ~= 'ENOENT' and code ~= 'ENOTDIR'
  end
  if stat.type ~= 'file' or stat.size > MAX_MANIFEST_SIZE then
    return true
  end
  local file = io.open(path, 'rb')
  local text = file and file:read(MAX_MANIFEST_SIZE)
  if file then
    file:close()
  end
  -- JSON can also spell a letter as \u0069.
  return not text
    or not pcall(vim.json.decode, text)
    or text:find('\\u', 1, true) ~= nil
    or text:lower():find('csharpier', 1, true) ~= nil
end

---Whether `dotnet csharpier` could start anything here. It runs a tool from a manifest in the working
---directory or a parent, or a `dotnet-csharpier` program on PATH. This does not check whether the
---tool is restored or whether `isRoot` hides the manifest.
---@param cwd string
---@return boolean
local function may_use_dotnet(cwd)
  if vim.fn.executable('dotnet') == 0 then
    return false
  end
  if vim.fn.executable('dotnet-csharpier') == 1 then
    return true
  end
  for dir in vim.fs.parents(vim.fs.joinpath(cwd, 'file')) do
    for _, name in ipairs({ '.config/dotnet-tools.json', 'dotnet-tools.json' }) do
      if may_offer_csharpier(vim.fs.joinpath(dir, name)) then
        return true
      end
    end
  end
  return false
end

---@type { cwd: string, time: number, result: boolean }?
local last

---Conform waits for `dotnet csharpier --version` before the first format, often for seconds. Skip
---that where the answer can only be no. Everywhere else, keep Conform's own check.
---@return conform.FormatterConfigOverride
function M.formatter()
  local cwd = vim.uv.cwd()
  if not cwd then
    return {}
  end
  -- Conform asks several times per save, and the search is slow on network drives.
  local now = vim.uv.hrtime() / 1e6
  if not last or last.cwd ~= cwd or now - last.time > 1000 then
    last = { cwd = cwd, time = now, result = may_use_dotnet(cwd) }
  end
  if last.result then
    return {}
  end
  return { command = 'csharpier', args = { 'format', '--stdin-path', '$FILENAME' } }
end

return M
