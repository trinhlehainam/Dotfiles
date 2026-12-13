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
  vim.api.nvim_create_autocmd('VimEnter', {
    once = true,
    callback = function()
      vim.schedule(function()
        local ok, err = xpcall(function()
          _G.nvim_test_check()
        end, debug.traceback)
        if not ok then
          record(report.errors, err)
        end
        -- Return to the main loop so deferred errors can reach ext_messages.
        vim.defer_fn(function()
          local path = vim.env.NVIM_TEST_ROOT .. '/report.json'
          assert(vim.fn.writefile({ vim.json.encode(report) }, path) == 0)
          vim.cmd('qa!')
        end, 100)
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

local function run(root, opts)
  local env = vim.tbl_extend('force', vim.fn.environ(), {
    XDG_CONFIG_HOME = root .. '/config',
    XDG_DATA_HOME = root .. '/data',
    XDG_STATE_HOME = root .. '/state',
    XDG_CACHE_HOME = root .. '/cache',
    NVIM_LOG_FILE = root .. '/nvim.log',
    NVIM_TEST_RUNNER = runner,
    NVIM_TEST_ROOT = root,
  })
  env.NVIM_APPNAME = nil
  env.NVIM = nil
  stage_lazy(env.XDG_DATA_HOME .. '/nvim/lazy/lazy.nvim')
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
  local result = vim
    .system(command, {
      cwd = opts.cwd or root,
      env = env,
      clear_env = true,
      text = true,
    })
    :wait(10000)

  local path = root .. '/report.json'
  local report = vim.fn.filereadable(path) == 1 and vim.json.decode(vim.fn.readfile(path)[1])
  if report and #report.warnings > 0 then
    io.stdout:write('Neovim child warnings\n', table.concat(report.warnings, '\n'), '\n')
  end
  if result.code ~= 0 or result.signal ~= 0 or not report or #report.errors > 0 then
    local status = ('Neovim child exit %d, signal %d, completed %s'):format(
      result.code,
      result.signal,
      tostring(report ~= false)
    )
    local errors = report and table.concat(report.errors, '\n') or ''
    error(table.concat({ status, errors, result.stdout, result.stderr }, '\n'), 0)
  end
  return result
end

function M.run(opts)
  local root = vim.fn.tempname()
  local ok, result = pcall(run, root, opts)
  vim.fn.delete(root, 'rf')
  if not ok then
    error(result, 2)
  end
  return result
end

return M
