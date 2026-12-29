---Utility helpers to safely detect executables in PATH.
---
---Why this exists:
--- - Some configs want to dynamically build `launch_menu` entries (or keybindings)
---   based on which shells/tools are actually installed.
--- - Avoids `os.execute(...)` checks on Windows which can spawn visible shell
---   windows and slow down startup when used repeatedly.
---
---Implementation notes:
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

-- Avoid a where.exe process for each shell already visible on the system drive.
-- Leave aliases, quoted paths and other drives to Windows. Probing an offline
-- network share here could double the time spent waiting for it.
local function on_system_drive(executable)
  if not executable:lower():match('^[%w._-]+%.exe$') then
    return false
  end
  local ok, path = pcall(os.getenv, 'PATH')
  if not ok or not path or path:find('"', 1, true) then
    return false
  end

  local drive = (os.getenv('SystemDrive') or 'C:'):lower()
  for dir in path:gmatch('[^;]+') do
    if dir:sub(1, 2):lower() == drive and dir:find('^[\\/]', 3) then
      local file = io.open(dir .. '\\' .. executable, 'rb')
      if file then
        file:close()
        return true
      end
    end
  end
  return false
end

---Checks whether `executable` can be resolved from `PATH`.
---
---On Windows, try a direct file lookup before `where.exe /Q`.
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
  if platform.is_win then
    if on_system_drive(executable) then
      cache[executable] = true
      return true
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
