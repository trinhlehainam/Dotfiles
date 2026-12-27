local M = {}

-- Errors after which libuv tries the next $PATH entry.
local try_next = { ENOENT = true, ENOTDIR = true, EACCES = true }

local installed

---libuv skips a script whose interpreter cannot start. A failed start has already opened the
---caller's pipes, so detect this beforehand instead of retrying.
---@param file string
---@return boolean
local function can_start(file)
  local fd = vim.uv.fs_open(file, 'r', 0)
  if not fd then
    return false
  end
  local head = vim.uv.fs_read(fd, 127, 0) or ''
  vim.uv.fs_close(fd)
  if head:sub(1, 2) ~= '#!' then
    return true
  end
  local interpreter, stop = head:match('^#![ \t]*(/[^ \t\n%z]+)([ \t\n%z]?)')
  if not interpreter or (stop == '' and #head == 127) then
    return false
  end
  local stat = vim.uv.fs_stat(interpreter)
  return stat ~= nil and stat.type == 'file' and vim.uv.fs_access(interpreter, 'X') == true
end

---Find the file libuv would start for a bare name. Return nil to leave the search to libuv.
---@param name string
---@param opts table
---@return string?
local function resolve(name, opts)
  local path
  if opts.env then
    -- libuv searches the child's $PATH, not Neovim's.
    for _, entry in ipairs(opts.env) do
      path = tostring(entry):match('^PATH=(.*)$')
      if path then
        break
      end
    end
  else
    path = vim.uv.os_getenv('PATH')
  end

  for dir in vim.gsplit(path or '', ':', { plain = true }) do
    -- A relative entry depends on opts.cwd.
    if dir:sub(1, 1) ~= '/' then
      return
    end
    local file = dir .. '/' .. name
    local stat, _, err = vim.uv.fs_stat(file)
    if stat then
      if stat.type == 'file' and vim.uv.fs_access(file, 'X') then
        return can_start(file) and file or nil
      end
    elseif not try_next[err] then
      return
    end
  end
end

---Start programs given by bare name through their full path.
---
---On macOS, and since 1.53 on Linux, libuv calls posix_spawn() for each $PATH entry until one
---works. Every failure starts and discards a process while the editor waits. Checking for the
---file first is far cheaper.
---Remove this once Neovim ships a libuv with https://github.com/libuv/libuv/pull/5390.
function M.setup()
  local searches_in_editor = vim.fn.has('mac') == 1 or vim.uv.version() >= 0x013500 -- 1.53.0
  if vim.fn.has('win32') == 1 or not searches_in_editor then
    return
  end

  local spawn = vim.uv.spawn
  if spawn == installed then
    return
  end
  installed = function(cmd, opts, on_exit)
    if type(cmd) == 'string' and not cmd:find('/', 1, true) and type(opts) == 'table' then
      cmd = resolve(cmd, opts) or cmd
    end
    return spawn(cmd, opts, on_exit)
  end
  vim.uv.spawn = installed
end

return M
