-- Mason and npm add a cmd.exe start to every native formatter. Only bypass the
-- exact launchers we know. Other installations must keep their own options.
local M = {}
local header = [[@ECHO off
GOTO start
:find_dp0
SET dp0=%~dp0
EXIT /b
:start
SETLOCAL
CALL :find_dp0
]]
local mason = header
  .. '\n'
  .. [[endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & "%dp0%\..\packages\]]
local stylua = mason .. [[stylua\stylua.exe" %*]]
local rustywind = mason .. [[rustywind\node_modules\.bin\rustywind.cmd" %*]]
local npm = header .. [["%dp0%\..\rustywind\bin\rustywind"   %*]]

local function matches(path, expected)
  local file = io.open(path, 'rb')
  if not file then
    return false
  end
  local text = file:read(4096)
  file:close()
  return text and text:gsub('\r\n', '\n'):gsub('\n$', '') == expected
end

---@param root string Mason install directory
function M.formatters(root)
  root = vim.fs.normalize(root)
  local function uses_mason(name, expected)
    local launcher = root .. '/bin/' .. name .. '.cmd'
    return vim.fs.normalize(vim.fn.exepath(name)):lower() == launcher:lower()
      and matches(launcher, expected)
  end

  local modules = root .. '/packages/rustywind/node_modules/'
  return {
    stylua = {
      command = function()
        local exe = root .. '/packages/stylua/stylua.exe'
        if uses_mason('stylua', stylua) and vim.fn.executable(exe) == 1 then
          return exe
        end
        return 'stylua'
      end,
    },
    rustywind = {
      command = function()
        local exe = modules .. 'rustywind/bin/rustywind.exe'
        if
          uses_mason('rustywind', rustywind)
          and matches(modules .. '.bin/rustywind.cmd', npm)
          and vim.fn.executable(exe) == 1
        then
          return exe
        end
        return 'rustywind'
      end,
    },
  }
end

return M
