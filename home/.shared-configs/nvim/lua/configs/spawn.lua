local M = {}

-- Errors after which libuv tries the next $PATH entry.
local try_next = { ENOENT = true, ENOTDIR = true, EACCES = true }

---libuv skips a script whose interpreter cannot start. A failed start has already opened the
---caller's pipes, so detect this beforehand instead of retrying.
---@param file string
---@return boolean
local function can_start(file)
  local fd = vim.uv.fs_open(file, 'r', 0)
  if not fd then
    return false
  end
  local head = vim.uv.fs_read(fd, 256, 0) or ''
  vim.uv.fs_close(fd)
  if head:sub(1, 2) ~= '#!' then
    return true
  end
  local interpreter = head:match('^#![ \t]*(/[^%s%z]+)[%s%z]')
  return interpreter ~= nil and vim.uv.fs_access(interpreter, 'X') == true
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
---libuv calls posix_spawn() for each $PATH entry until one works. Every failure starts and
---discards a process while the editor waits. Checking for the file first is far cheaper.
---Remove this once Neovim ships a libuv with https://github.com/libuv/libuv/pull/5390.
function M.setup()
  if vim.fn.has('win32') == 1 then
    return
  end

  local spawn = vim.uv.spawn
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.spawn = function(cmd, opts, on_exit)
    if type(cmd) == 'string' and not cmd:find('/', 1, true) and type(opts) == 'table' then
      cmd = resolve(cmd, opts) or cmd
    end
    return spawn(cmd, opts, on_exit)
  end
end

return M
