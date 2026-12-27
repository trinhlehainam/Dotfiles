local M = {}

-- The scripts in the npm packages 0.25.0 to 0.29.0. bin/rustywind passes its arguments on to the
-- program that get-exe.js names. Other versions of these files may do more, so they run as they are.
local SCRIPTS = {
  ['bin/rustywind'] = {
    size = 1985,
    sha256 = 'e4af31fe7157393d2c33d87c247d540bcd971e3b8f4aaf371d0c467cdde9b2c7',
  },
  ['get-exe.js'] = {
    size = 2178,
    sha256 = '03963b8a5b036a27b850cd0686328f3289fad8e87762dab163768573a8882b44',
  },
}

-- The packages that get-exe.js names, by system and machine. On ARM Linux it also has to detect the
-- C library, and Windows has its own launchers, so both keep the script.
local PLATFORMS = {
  Linux = { x86_64 = 'rustywind-linux-x64-musl' },
  Darwin = { arm64 = 'rustywind-darwin-arm64', x86_64 = 'rustywind-darwin-x64' },
}

---@param path string
---@return boolean
local function is_file(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == 'file'
end

---@param path string
---@param script { size: integer, sha256: string }
---@return boolean
local function is_script(path, script)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' or stat.size ~= script.size then
    return false
  end
  local file = io.open(path, 'rb')
  local text = file and file:read(script.size)
  if file then
    file:close()
  end
  return text ~= nil and vim.fn.sha256(text) == script.sha256
end

---@return string?
local function find_program()
  local uname = vim.uv.os_uname()
  local platform = (PLATFORMS[uname.sysname] or {})[uname.machine]
  local wrapper = platform and vim.uv.fs_realpath(vim.fn.exepath('rustywind'))
  local root = wrapper and wrapper:match('^(.*/node_modules/rustywind)/bin/rustywind$')
  if not root then
    return nil
  end
  for name, script in pairs(SCRIPTS) do
    if not is_script(vim.fs.joinpath(root, name), script) then
      return nil
    end
  end
  -- Node.js uses the first of these that has a package.json.
  for _, modules in ipairs({ vim.fs.joinpath(root, 'node_modules'), vim.fs.dirname(root) }) do
    if is_file(vim.fs.joinpath(modules, platform, 'package.json')) then
      local program = vim.fs.joinpath(modules, platform, 'rustywind')
      return is_file(program) and vim.fn.executable(program) == 1 and program or nil
    end
  end
end

---Mason installs rustywind from npm, where the command is a Node.js script that starts the real
---program. Start that program, because Node.js uses a large part of the format time limit.
---@return string command
function M.command()
  return find_program() or 'rustywind'
end

return M
