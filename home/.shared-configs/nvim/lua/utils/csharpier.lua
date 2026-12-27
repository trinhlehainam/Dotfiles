local M = {}

local ENOENT, ENOTDIR = 2, 20

---Whether `dotnet csharpier` could start anything here. It runs a tool from a manifest in the working
---directory or a parent, or a `dotnet-csharpier` program on PATH. Only a certain "no" matters: this
---does not check whether the tool is restored or whether `isRoot` hides the manifest.
---@param cwd string
---@return boolean
local function may_use_dotnet(cwd)
  if vim.fn.executable('dotnet-csharpier') == 1 then
    return true
  end
  for dir in vim.fs.parents(vim.fs.joinpath(cwd, 'file')) do
    for _, name in ipairs({ '.config/dotnet-tools.json', 'dotnet-tools.json' }) do
      local file, _, code = io.open(vim.fs.joinpath(dir, name), 'r')
      if file then
        local text = file:read('*a')
        file:close()
        if not text or text:lower():find('csharpier', 1, true) then
          return true
        end
      elseif code ~= ENOENT and code ~= ENOTDIR then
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
