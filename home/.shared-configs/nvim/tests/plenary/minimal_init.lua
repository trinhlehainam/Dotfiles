local init_path = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')
local test_root = vim.fn.fnamemodify(init_path, ':h')
local repo_root = vim.fn.fnamemodify(test_root, ':h:h')

vim.opt.runtimepath:prepend(repo_root)
local plugin_root = vim.fn.stdpath('data') .. '/lazy/'
for _, plugin in ipairs({
  { name = 'plenary.nvim', env = 'PLENARY_DIR' },
  { name = 'codesettings.nvim', env = 'CODESETTINGS_DIR' },
  { name = 'conform.nvim', env = 'CONFORM_DIR' },
}) do
  local override = vim.env[plugin.env]
  local path = override and override ~= '' and vim.fs.abspath(override)
    or plugin_root .. plugin.name
  if vim.fn.isdirectory(path) == 0 then
    vim.api.nvim_err_writeln(plugin.name .. ' not found at ' .. path)
    vim.cmd.cquit({ count = 1 })
  end
  vim.opt.runtimepath:prepend(path)
  if plugin.name == 'codesettings.nvim' then
    vim.g.project_settings_test_codesettings_dir = path
  end
end
vim.g.project_settings_test_repo_root = repo_root
vim.cmd('cd ' .. vim.fn.fnameescape(repo_root))

vim.opt.packpath = ''
vim.opt.shadafile = 'NONE'
vim.opt.swapfile = false
vim.opt.more = false
vim.opt.shortmess:append('I')

vim.cmd('runtime plugin/plenary.vim')

vim.o.verbose = 0
vim.o.undofile = false

package.path = table.concat({
  repo_root .. '/tests/plenary/helpers/?.lua',
  repo_root .. '/tests/plenary/helpers/?/init.lua',
  package.path,
}, ';')

vim.cmd('filetype on')

local function discover(directory, paths)
  local scan = assert(vim.uv.fs_scandir(directory))
  while true do
    local name, kind = vim.uv.fs_scandir_next(scan)
    if not name then
      assert(not kind, kind)
      return
    end
    local path = directory .. '/' .. name
    kind = kind or assert(vim.uv.fs_lstat(path)).type
    if kind == 'directory' then
      discover(path, paths)
    elseif kind == 'file' and name:match('_spec%.lua$') then
      paths[#paths + 1] = path
    end
  end
end

vim.api.nvim_create_user_command('DotfilesTest', function(opts)
  local spec = opts.fargs[1] or vim.env.SPEC
  if spec and spec ~= '' then
    assert(vim.fn.filereadable(spec) == 1, 'Spec is not readable: ' .. spec)
    local repo_home = vim.fn.fnamemodify(repo_root, ':h:h')
    for index = 2, #opts.fargs do
      local path = repo_home .. '/' .. opts.fargs[index]
      assert(
        vim.fn.filereadable(path) == 1,
        'Integration requires a full checkout. Missing file: ' .. path
      )
    end
    return require('plenary.busted').run(spec)
  end

  -- Plenary's external finder can report success with no paths.
  local paths = {}
  local directory = test_root .. '/spec'
  discover(directory, paths)
  assert(#paths > 0, 'No *_spec.lua files found in ' .. directory)
  table.sort(paths)

  local command = {
    vim.v.progpath,
    '--headless',
    '--noplugin',
    '-u',
    init_path,
    '-c',
    'DotfilesTest',
    '-c',
    'cquit 1',
  }
  local failed = false
  -- These specs repeatedly launch Git in disposable repositories.
  local timeouts = {}
  if vim.fn.has('win32') == 1 then
    timeouts['diffview_write_spec.lua'] = 360000
    timeouts['diffview_history_spec.lua'] = 360000
    timeouts['diffview_source_spec.lua'] = 360000
    timeouts['diffview_mixed_spec.lua'] = 360000
    timeouts['diffview_order_spec.lua'] = 360000
    timeouts['git_diffview_codelens_spec.lua'] = 90000
  end
  for _, path in ipairs(paths) do
    io.stdout:write('Scheduling: ', path, '\n')
    io.stdout:flush()
    local timeout = timeouts[vim.fs.basename(path)] or 50000
    local result = vim.system(command, { env = { SPEC = path } }):wait(timeout)
    io.stdout:write(result.stdout)
    io.stdout:flush()
    if result.stderr ~= '' then
      io.stderr:write(result.stderr, '\n')
    end
    if result.code ~= 0 or result.signal ~= 0 then
      io.stderr:write(
        ('%s exited with code %d, signal %d\n'):format(path, result.code, result.signal)
      )
      failed = true
    end
  end
  vim.cmd.cquit({ count = failed and 1 or 0 })
end, { nargs = '*' })
