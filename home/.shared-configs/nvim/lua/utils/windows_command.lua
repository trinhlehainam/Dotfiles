-- On Windows, Mason links and npm launchers are .cmd files. Each run then starts cmd.exe before the
-- real program. These helpers find that program, so that conform can start it directly.
local M = {}

-- The exact text around the target in these files. A launcher that differs is run as it is.
-- https://github.com/mason-org/mason.nvim/blob/main/lua/mason-core/installer/linker.lua
-- https://github.com/npm/cmd-shim/blob/main/lib/index.js
local HEAD = table.concat({
  '@ECHO off',
  'GOTO start',
  ':find_dp0',
  'SET dp0=%~dp0',
  'EXIT /b',
  ':start',
  'SETLOCAL',
  'CALL :find_dp0',
  '',
}, '\n')
local RUN = 'endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & '
local MASON_LINK = HEAD .. '\n' .. RUN .. '"%dp0%\\'
local NODE_LAUNCHER = table.concat({
  HEAD,
  'IF EXIST "%dp0%\\node.exe" (',
  '  SET "_prog=%dp0%\\node.exe"',
  ') ELSE (',
  '  SET "_prog=node"',
  '  SET PATHEXT=%PATHEXT:;.JS;=;%',
  ')',
  '',
  RUN .. '"%_prog%"  "%dp0%\\',
}, '\n')

-- For a native program. cmd.exe adds the .exe itself.
local NATIVE_LAUNCHER = HEAD .. '"%dp0%\\'

---@param path string
---@return boolean
local function is_file(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == 'file'
end

---@param launcher string Path of a .cmd file.
---@return string? path Existing file that the launcher runs.
---@return boolean? is_script The file is a Node.js script.
local function read_launcher(launcher)
  local file = io.open(launcher, 'rb')
  if not file then
    return nil
  end
  local text = vim.trim((file:read('*a') or ''):gsub('\r\n', '\n'))
  file:close()

  for _, prefix in ipairs({ MASON_LINK, NODE_LAUNCHER, NATIVE_LAUNCHER }) do
    local target = vim.startswith(text, prefix)
      and text:sub(#prefix + 1):match('^([^"%%\n]+)" +%%%*$')
    if target then
      local path = vim.fs.normalize(vim.fs.dirname(launcher) .. '/' .. target:gsub('\\', '/'))
      if prefix == NATIVE_LAUNCHER and not path:lower():match('%.exe$') then
        path = path .. '.exe'
      end
      return is_file(path) and path or nil, prefix == NODE_LAUNCHER
    end
  end
end

---Find the file behind a .cmd file written by Mason or npm.
---@param command string
---@return string? target Nil when the command must be run as it is.
---@return string? node Node.js program for a target that is a script.
local function resolve(command)
  local path = vim.fs.normalize(vim.fn.exepath(command))
  -- Mason links a Node.js tool to its npm launcher.
  for _ = 1, 2 do
    if not path:lower():match('%.cmd$') then
      return nil
    end
    local target, is_script = read_launcher(path)
    if not target then
      return nil
    elseif is_script then
      local node = vim.fs.dirname(path) .. '/node.exe'
      node = is_file(node) and node or vim.fn.exepath('node')
      if node:lower():match('%.exe$') then
        return target, node
      end
      return nil
    elseif target:lower():match('%.exe$') then
      return target
    end
    path = target
  end
end

local function evaluate(value, config, ctx)
  if type(value) == 'function' then
    return value(config, ctx)
  end
  return value
end

---Add overrides that start the program behind a formatter's .cmd file.
---@param names string[] Formatters that conform defines.
function M.setup_formatters(names)
  local conform = require('conform')
  local group = vim.api.nvim_create_augroup('dotfiles-windows-command', { clear = true })
  local starting ---@type string?
  local use_launcher = {} ---@type table<string, boolean>

  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'ConformFormatPre',
    desc = 'Note which formatter conform is about to start',
    callback = function(args)
      starting = vim.tbl_get(args, 'data', 'formatter', 'name')
    end,
  })

  -- prettierd starts a background process first. When a save reaches its time limit, conform stops
  -- the process that it started: Node.js, perhaps too early, or only cmd.exe. So run the launcher
  -- after a stopped direct start, or the background process might never start. Conform reports a
  -- process that printed nothing as an unknown error; a syntax error in the file has a message.
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'ConformFormatPost',
    desc = 'Run the launcher once after a stopped direct start',
    callback = function(args)
      local name = vim.tbl_get(args, 'data', 'formatter', 'name')
      if name then
        local message = vim.tbl_get(args.data, 'err', 'message') or ''
        use_launcher[name] = message:find('unknown error', 1, true) ~= nil
          and not use_launcher[name]
      end
    end,
  })

  for _, name in ipairs(names) do
    local ok, base = pcall(require, 'conform.formatters.' .. name)
    if ok and base.command then
      local override = {}
      local args_with_script ---@type string[]?

      function override.command(config, ctx)
        local is_start = starting == name
        starting, args_with_script = nil, nil

        local command = evaluate(base.command, config, ctx)
        local target, node = resolve(command)
        if not node then
          return target or command
        end

        -- Node.js is only the right command together with the script. Keep the launcher when someone
        -- just asks for the command, or when a project replaces or extends the arguments.
        local key = ctx.range and config.range_args and 'range_args' or 'args'
        if not is_start or use_launcher[name] or config[key] ~= override[key] then
          return command
        end
        local args = evaluate(base[key], config, ctx)
        if type(args) ~= 'table' then
          return command
        end
        args_with_script = vim.list_extend({ target }, args)
        return node
      end

      for _, key in ipairs({ 'args', 'range_args' }) do
        if base[key] then
          override[key] = function(config, ctx)
            return args_with_script or evaluate(base[key], config, ctx)
          end
        end
      end

      conform.formatters[name] = override
    end
  end
end

return M
