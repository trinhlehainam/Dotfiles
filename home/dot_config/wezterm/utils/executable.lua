---Utility helpers to safely detect executables in PATH.
---
---Why this exists:
--- - Some configs want to dynamically build `launch_menu` entries (or keybindings)
---   based on which shells/tools are actually installed.
--- - Avoids `os.execute(...)` checks on Windows which can spawn visible shell
---   windows and slow down startup when used repeatedly.
---
---Implementation notes:
--- - On Windows, `PATH` is searched in Lua first because each `where.exe` process
---   costs hundreds of milliseconds. `os.getenv('PATH')` is the registry `PATH`
---   that WezTerm launches programs with, so a file found there can be started.
---   `where.exe` uses the older process `PATH` and still decides everything else.
--- - Uses `wezterm.run_child_process` so checks are silent/non-interactive.
--- - `wezterm.run_child_process` is not safe to call during module load (`require`).
---   Only call `M.exists()`/`M.first()` from `apply_to_config`, event handlers,
---   or other runtime callbacks.
---   Ref: https://github.com/wezterm/wezterm/issues/6226
--- - Caches results per executable name to avoid repeating process spawns.
---
---References:
--- - https://github.com/pasanec/wezterm_win/blob/main/wezterm.lua
--- - https://github.com/wezterm/wezterm/issues/5963#issuecomment-2533250740
---
local M = {}

local wezterm = require('wezterm') ---@type Wezterm
local platform = require('utils.platform')

---@type table<string, boolean>
local cache = {}

local ENOENT = 2

---Search the Windows `PATH` directories on the system drive.
---@param executable string
---@return boolean found
---@return boolean absent every directory was searched and none has the file
local function find_on_windows_path(executable)
  local ok, path = pcall(os.getenv, 'PATH')
  -- Quotes can hide a `;`, and `where.exe` accepts patterns.
  if not ok or not path or path:find('"', 1, true) or executable:find('[^%w._-]') then
    return false, false
  end

  local drive = (os.getenv('SystemDrive') or 'C:'):lower()
  local absent = true
  for dir in path:gmatch('[^;]+') do
    -- Leave other drives and network paths to `where.exe`: an unreachable server
    -- blocks for seconds, and probing it here as well would double the wait.
    if dir:sub(1, 2):lower() == drive and dir:find('^[\\/]', 3) then
      local file, _, code = io.open(dir .. '\\' .. executable, 'rb')
      if file then
        file:close()
        return true, false
      end
      -- App execution aliases exist but cannot be opened.
      absent = absent and code == ENOENT
    else
      absent = false
    end
  end

  return false, absent
end

---Checks whether `executable` can be resolved from `PATH`.
---
---On Windows, searches `PATH` in Lua, then asks `where.exe /Q`. A negative
---answer is kept across reloads only when the search covered all of `PATH`.
---On non-Windows, uses `sh -c "command -v ..."`.
---
---Result is cached for the lifetime of the config Lua state.
---@param executable string
---@return boolean
function M.exists(executable)
  if cache[executable] ~= nil then
    return cache[executable]
  end

  local args = {}
  local missing_key = nil
  if platform.is_win then
    local found, absent = find_on_windows_path(executable)
    if absent then
      missing_key = 'missing_executable_' .. executable
    end
    if found or (missing_key and wezterm.GLOBAL[missing_key]) then
      cache[executable] = found
      return found
    end
    args = { 'where.exe', '/Q', executable }
  else
    args = { 'sh', '-c', string.format('command -v %q >/dev/null 2>&1', executable) }
  end

  local ok, success = pcall(wezterm.run_child_process, args)
  if not ok then
    return false
  end

  local exists = success == true
  cache[executable] = exists
  if missing_key and not exists then
    wezterm.GLOBAL[missing_key] = true
  end
  return exists
end

---@param executables string[]
---@return string|nil
function M.first(executables)
  for _, executable in ipairs(executables) do
    if M.exists(executable) then
      return executable
    end
  end

  return nil
end

return M
