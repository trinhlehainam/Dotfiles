local M = {}

-- bin/rustywind of the npm packages 0.25.0 to 0.29.0. It only passes its arguments on to the program
-- of the installed platform package. A different file may do more, so it is run as it is.
local WRAPPER_SHA256 = 'e4af31fe7157393d2c33d87c247d540bcd971e3b8f4aaf371d0c467cdde9b2c7'

---Mason installs rustywind from npm, where the command is a Node.js script that starts the real
---program. Find that program, because starting Node.js uses a large part of the format time limit.
---@return string command
function M.command()
  local system = ({ Darwin = 'darwin', Linux = 'linux' })[vim.uv.os_uname().sysname]
  local wrapper = system and vim.uv.fs_realpath(vim.fn.exepath('rustywind'))
  local package = wrapper and wrapper:match('^(.*/node_modules/rustywind)/bin/rustywind$')
  local file = package and io.open(wrapper, 'rb')
  if not file then
    return 'rustywind'
  end
  local text = file:read('*a')
  file:close()
  -- Without the first check, a native program here would be hashed as a whole.
  if not text or not vim.startswith(text, '#!') or vim.fn.sha256(text) ~= WRAPPER_SHA256 then
    return 'rustywind'
  end

  -- npm installs only the package for this platform, either inside rustywind or beside it.
  local programs = {}
  for _, modules in ipairs({ package .. '/node_modules', vim.fs.dirname(package) }) do
    for name in vim.fs.dir(modules) do
      if vim.startswith(name, 'rustywind-') then
        programs[#programs + 1] = vim.fs.joinpath(modules, name, 'rustywind')
      end
    end
  end
  local program = programs[1]
  if
    #programs == 1
    and program:find('/rustywind-' .. system .. '-', 1, true)
    and vim.fn.executable(program) == 1
  then
    return program
  end
  return 'rustywind'
end

return M
