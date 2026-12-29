local M = {}
local runner = vim.fs.abspath(debug.getinfo(1, 'S').source:sub(2))
local levels = vim.log.levels

function M.lazy_options()
  return {
    install = { missing = false },
    checker = { enabled = false },
    change_detection = { enabled = false },
    readme = { enabled = false },
    performance = { rtp = { reset = false } },
  }
end

-- Run from --cmd so the observer is installed before any init or plugin script.
function M.watch()
  local report = { errors = {}, warnings = {} }
  local function record(list, message)
    local text = type(message) == 'table' and table.concat(message, '\n') or tostring(message)
    if not vim.tbl_contains(list, text) then
      list[#list + 1] = text
    end
  end
  local function record_notification(message, level)
    if type(level) == 'string' then
      level = levels[level:upper()]
    end
    if level == levels.ERROR then
      record(report.errors, message)
    elseif level == levels.WARN then
      record(report.warnings, message)
    end
  end

  local messages = {
    emsg = report.errors,
    echoerr = report.errors,
    lua_error = report.errors,
    rpc_error = report.errors,
    wmsg = report.warnings,
  }
  vim.ui_attach(
    vim.api.nvim_create_namespace('isolated-child'),
    { ext_messages = true, set_cmdheight = false },
    function(event, kind, chunks)
      local list = event == 'msg_show' and messages[kind]
      if list then
        local text = {}
        for _, chunk in ipairs(chunks) do
          text[#text + 1] = chunk[2]
        end
        record(list, table.concat(text))
      end
    end
  )
  local notify = vim.notify
  vim.notify = function(message, level, opts)
    record_notification(message, level)
    return notify(message, level, opts)
  end

  vim.opt.runtimepath:prepend(vim.fn.stdpath('data') .. '/lazy/lazy.nvim')
  -- Lazy can catch a failed source or setup and notify through a replacement UI.
  local lazy_util = require('lazy.core.util')
  local lazy_notify = lazy_util.notify
  lazy_util.notify = function(message, opts)
    record_notification(message, opts and opts.level)
    return lazy_notify(message, opts)
  end

  vim.o.more = false
  local function check(callback, ...)
    local ok, err = xpcall(callback, debug.traceback, ...)
    if not ok then
      record(report.errors, err)
    end
  end
  vim.api.nvim_create_autocmd('VimEnter', {
    once = true,
    callback = function()
      vim.schedule(function()
        check(function()
          _G.nvim_test_check()
        end)
        -- Return to the main loop so deferred errors can reach ext_messages.
        vim.defer_fn(function()
          if _G.nvim_test_after_drain then
            check(_G.nvim_test_after_drain, record_notification)
          end
          local path = vim.env.NVIM_TEST_ROOT .. '/report.json'
          assert(vim.fn.writefile({ vim.json.encode(report) }, path) == 0)
          vim.cmd('qa!')
        end, tonumber(vim.env.NVIM_TEST_DRAIN_MS))
      end)
    end,
  })
end

local function stage_lazy(target)
  local source = vim.env.LAZY_DIR or vim.fn.stdpath('data') .. '/lazy/lazy.nvim'
  assert(vim.fn.isdirectory(source .. '/lua/lazy') == 1, 'lazy.nvim missing; set LAZY_DIR')
  vim.fn.mkdir(target, 'p')
  for path, kind in
    vim.fs.dir(source, {
      depth = math.huge,
      skip = function(dir)
        return dir ~= '.git'
      end,
    })
  do
    if kind == 'directory' and path ~= '.git' then
      vim.fn.mkdir(target .. '/' .. path, 'p')
    elseif kind == 'file' then
      assert(vim.uv.fs_copyfile(source .. '/' .. path, target .. '/' .. path))
    end
  end
end

local function run(root, opts, staged)
  local env = vim.tbl_extend('force', vim.fn.environ(), {
    XDG_CONFIG_HOME = root .. '/config',
    XDG_DATA_HOME = root .. '/data',
    XDG_STATE_HOME = root .. '/state',
    XDG_CACHE_HOME = root .. '/cache',
    NVIM_LOG_FILE = root .. '/nvim.log',
    NVIM_TEST_DRAIN_MS = tostring(opts.drain_ms or 100),
    NVIM_TEST_RUNNER = runner,
    NVIM_TEST_ROOT = root,
  })
  env.NVIM_APPNAME = nil
  env.NVIM = nil
  local lazy_dir = env.XDG_DATA_HOME
    .. (vim.fn.has('win32') == 1 and '/nvim-data' or '/nvim')
    .. '/lazy/lazy.nvim'
  if staged then
    assert(vim.fn.isdirectory(lazy_dir .. '/lua/lazy') == 1, 'staged lazy.nvim is missing')
  else
    stage_lazy(lazy_dir)
  end
  local init = root .. '/init.lua'
  assert(vim.fn.writefile(vim.split(opts.init, '\n', { plain = true }), init) == 0)
  local command = {
    vim.v.progpath,
    '--headless',
    '-i',
    'NONE',
    '--cmd',
    'lua dofile(vim.env.NVIM_TEST_RUNNER).watch()',
    '-u',
    init,
  }
  vim.list_extend(command, opts.files or {})
  local timeout = opts.timeout_ms or 10000
  if staged then
    -- On Windows the revision checks alone can use most of the first 30 seconds.
    timeout = vim.fn.has('win32') == 1 and 60000 or 30000
  end
  local result = vim
    .system(command, {
      cwd = opts.cwd or root,
      env = env,
      clear_env = true,
      text = true,
    })
    :wait(timeout)

  local path = root .. '/report.json'
  local report = vim.fn.filereadable(path) == 1 and vim.json.decode(vim.fn.readfile(path)[1])
  if report and #report.warnings > 0 then
    io.stdout:write('Neovim child warnings\n', table.concat(report.warnings, '\n'), '\n')
  end
  return result, report
end

local function failure(result, report)
  if result.code ~= 0 or result.signal ~= 0 or not report or #report.errors > 0 then
    local status = ('Neovim child exit %d, signal %d, completed %s'):format(
      result.code,
      result.signal,
      tostring(report ~= false)
    )
    local errors = report and table.concat(report.errors, '\n') or ''
    return status .. '\n' .. errors
  end
end

function M.run(opts)
  local root = vim.fn.tempname()
  local ok, result, report = pcall(run, root, opts)
  vim.fn.delete(root, 'rf')
  if not ok then
    error(result, 2)
  end
  local err = failure(result, report)
  if err then
    error(table.concat({ err, result.stdout, result.stderr }, '\n'), 2)
  end
  return result
end

function M.run_staged(root, opts)
  local result, report = run(root, opts, true)
  io.stdout:write(result.stdout)
  io.stdout:flush()
  io.stderr:write(result.stderr)
  local err = failure(result, report)
  if err then
    io.stderr:write(err, '\n')
  end
  return err == nil
end

return M
