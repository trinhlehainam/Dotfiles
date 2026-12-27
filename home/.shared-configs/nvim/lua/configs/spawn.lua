local M = {}

-- Errors after which libuv tries the next $PATH entry.
local try_next = { ENOENT = true, ENOTDIR = true, EACCES = true }

local installed
local is_mac = vim.fn.has('mac') == 1

---@param file string
---@param size integer
---@param offset? integer
---@return string
local function read(file, size, offset)
  local fd = vim.uv.fs_open(file, 'r', 0)
  if not fd then
    return ''
  end
  local data = vim.uv.fs_read(fd, size, offset or 0) or ''
  vim.uv.fs_close(fd)
  return data
end

---@param data string
---@param offset integer Zero-based, as in the ELF specification.
---@param size integer
local function little_endian(data, offset, size)
  local value = 0
  for i = offset + size, offset + 1, -1 do
    value = value * 256 + data:byte(i)
  end
  return value
end

-- Class, byte order and machine of Neovim itself. Other binaries may need an emulator.
local function elf_kind(head)
  return head:sub(5, 6) .. head:sub(19, 20)
end
local own_kind = elf_kind(read(vim.uv.exepath() or '', 20))

---@param head string
---@param file string
---@return string? loader Empty for a static binary, nil when unknown.
local function elf_loader(head, file)
  -- Only 64-bit little-endian. Bytes 9 to 16 are zero apart from the OS ABI: AppImages use them.
  if #head < 64 or head:sub(5, 6) ~= '\2\1' or elf_kind(head) ~= own_kind then
    return
  end
  if head:sub(9, 16):find('[^%z\3]') then
    return
  end
  local table_at, entry_size = little_endian(head, 32, 8), little_endian(head, 54, 2)
  local count = little_endian(head, 56, 2)
  if entry_size ~= 56 or table_at + count * entry_size > #head then
    return
  end
  for entry = table_at, table_at + (count - 1) * entry_size, entry_size do
    if little_endian(head, entry, 4) == 3 then -- PT_INTERP
      local from, size = little_endian(head, entry + 8, 8), little_endian(head, entry + 32, 8)
      if size > 4096 then
        return
      end
      local name = from + size <= #head and head:sub(from + 1, from + size)
        or read(file, size, from)
      return name:match('^(/[^%z]+)%z')
    end
  end
  return ''
end

---@param file string
---@return boolean
local function is_executable(file)
  local stat = vim.uv.fs_stat(file)
  return stat ~= nil and stat.type == 'file' and vim.uv.fs_access(file, 'X') == true
end

---Whether an executable file certainly gets past the errors after which libuv tries the next
---entry. A failed start has already opened the caller's pipes, so retrying is not possible.
---@param file string
---@param depth? integer
---@return boolean
local function can_start(file, depth)
  local head = read(file, 1024)
  if head:sub(1, 4) == '\127ELF' then
    local loader = elf_loader(head, file)
    return loader == '' or (loader ~= nil and is_executable(loader))
  end
  if is_mac and (head:sub(1, 4) == '\207\250\237\254' or head:sub(1, 4) == '\202\254\186\190') then
    return true -- Mach-O: every binary uses the system's loader.
  end
  -- Old Linux kernels read 128 bytes of a script. Only spaces, tabs and newlines end the name.
  local line = head:sub(1, 127)
  local interpreter, stop = line:match('^#![ \t]*(/[^ \t\n%z]+)([ \t\n%z]?)')
  depth = depth or 1
  return interpreter ~= nil
    and (stop ~= '' or #line < 127)
    and depth < 4
    and is_executable(interpreter)
    and can_start(interpreter, depth + 1)
end

---Find the file libuv would start for a bare name. Return nil to leave the search to libuv.
---@param name string
---@param opts table
---@return string?
local function resolve(name, opts)
  if opts.uid or opts.gid then
    return -- Another user may have other permissions.
  end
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
