local join = vim.fs.joinpath
local HEAD =
  '@ECHO off\nGOTO start\n:find_dp0\nSET dp0=%~dp0\nEXIT /b\n:start\nSETLOCAL\nCALL :find_dp0\n\n'
local RUN = 'endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & '

-- Same text as mason-core/installer/linker.lua and npm's cmd-shim write.
local function mason_link(target)
  return HEAD .. RUN .. '"%dp0%\\' .. target .. '" %*'
end

local function npm_launcher(target)
  local text = HEAD
    .. 'IF EXIST "%dp0%\\node.exe" (\n  SET "_prog=%dp0%\\node.exe"\n) ELSE (\n  SET "_prog=node"\n'
    .. '  SET PATHEXT=%PATHEXT:;.JS;=;%\n)\n\n'
    .. RUN
    .. '"%_prog%"  "%dp0%\\'
    .. target
    .. '" %*\n'
  return (text:gsub('\n', '\r\n'))
end

local function native_launcher(target)
  local text = HEAD:gsub('\n$', '') .. '"%dp0%\\' .. target .. '"   %*\n'
  return (text:gsub('\n', '\r\n'))
end

describe('programs behind Windows launchers', function()
  local conform = require('conform')
  local runner = require('conform.runner')
  local root, bin, bufnr, exepath, formatters

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local file = assert(io.open(path, 'wb'))
    file:write(text or '')
    file:close()
    vim.uv.fs_chmod(path, 493)
    return path
  end

  local function link(name, target)
    return write(join(bin, name .. '.cmd'), mason_link('..\\packages\\' .. target))
  end

  ---@return string[] argv
  local function start(name, range)
    vim.api.nvim_exec_autocmds('User', {
      pattern = 'ConformFormatPre',
      data = { formatter = { name = name } },
    })
    local config = assert(conform.get_formatter_config(name, bufnr))
    return vim.tbl_map(function(value)
      return vim.fs.normalize(value)
    end, runner.build_cmd(name, runner.build_context(bufnr, config, range), config))
  end

  ---Run conform itself with a stubbed process.
  ---@return string[][] started First two arguments of each process.
  local function format(names, result)
    result = result or { code = 0, stdout = 'text\n', stderr = '' }
    local started, system, executable = {}, vim.system, vim.fn.executable
    vim.fn.executable = function()
      return 1
    end
    vim.system = function(command, _, on_exit)
      started[#started + 1] = vim.tbl_map(vim.fs.normalize, vim.list_slice(command, 1, 2))
      vim.schedule(function()
        on_exit(result)
      end)
      return {} -- Without a pid, conform has nothing to stop before the next run.
    end
    local ok, err = pcall(conform.format, {
      bufnr = bufnr,
      formatters = names,
      timeout_ms = 5000,
      quiet = true,
    })
    vim.system, vim.fn.executable = system, executable
    assert(ok, err)
    return started
  end

  local function setup(...)
    require('utils.windows_command').setup_formatters({ ... })
  end

  local script, launcher, node, file
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
    bin = join(root, 'mason dir', 'bin')
    formatters, conform.formatters = conform.formatters, {}
    file = join(root, 'project', 'a.ts')
    bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(bufnr, file)
    file = vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr))
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'text' })

    node = write(join(root, 'nodejs', 'node.exe'))
    local modules = join(root, 'mason dir', 'packages', 'prettierd', 'node_modules')
    script = write(join(modules, '@fsouza', 'prettierd', 'bin', 'prettierd'))
    write(
      join(modules, '.bin', 'prettierd.cmd'),
      npm_launcher('..\\@fsouza\\prettierd\\bin\\prettierd')
    )
    launcher = link('prettierd', 'prettierd\\node_modules\\.bin\\prettierd.cmd')

    exepath = vim.fn.exepath
    vim.fn.exepath = function(name)
      name = name:gsub('%.cmd$', '')
      if name == 'node' then
        return node
      end
      local path = join(bin, name .. '.cmd')
      return vim.uv.fs_stat(path) and path or exepath(name)
    end
  end)

  after_each(function()
    vim.fn.exepath, conform.formatters = exepath, formatters
    pcall(vim.api.nvim_del_augroup_by_name, 'dotfiles-windows-command')
    vim.api.nvim_buf_delete(bufnr, { force = true })
    vim.fn.delete(root, 'rf')
  end)

  it('starts the .exe behind a Mason link with unchanged arguments', function()
    local program = write(join(root, 'mason dir', 'packages', 'stylua', 'stylua.exe'))
    link('stylua', 'stylua\\stylua.exe')
    local before = start('stylua')
    setup('stylua')
    local after = start('stylua')
    assert.equals(program, after[1])
    assert.same(vim.list_slice(before, 2), vim.list_slice(after, 2))
    assert.equals(program, vim.fs.normalize(conform.get_formatter_info('stylua', bufnr).command))
  end)

  it('starts Node.js with the script of a Node.js tool', function()
    setup('prettierd')
    assert.same({ node, script, file }, start('prettierd'))
    local range = { start = { 1, 0 }, ['end'] = { 1, 0 } }
    assert.same(
      { node, script, file, '--range-start=0', '--range-end=0' },
      start('prettierd', range)
    )
  end)

  it('covers every formatter of a list in a real conform run', function()
    local modules = join(root, 'mason dir', 'packages', 'rustywind', 'node_modules')
    write(join(modules, 'rustywind', 'bin', 'rustywind'))
    local wind = write(join(modules, 'rustywind', 'bin', 'rustywind.exe'))
    write(join(modules, '.bin', 'rustywind.cmd'), native_launcher('..\\rustywind\\bin\\rustywind'))
    link('rustywind', 'rustywind\\node_modules\\.bin\\rustywind.cmd')
    setup('rustywind', 'prettierd')
    assert.same({ { wind, '--stdin' }, { node, script } }, format({ 'rustywind', 'prettierd' }))

    -- Without the .exe, the target is a program for another system.
    vim.fn.delete(wind)
    assert.equals('rustywind.cmd', vim.fs.basename(start('rustywind')[1]))
  end)

  it('prefers a node.exe beside the npm launcher', function()
    local own = write(join(vim.fs.dirname(script), '../../../.bin/node.exe'))
    setup('prettierd')
    assert.equals(vim.fs.normalize(own), start('prettierd')[1])
  end)

  it('reports the launcher to callers that only ask for the command', function()
    setup('prettierd')
    -- Such a caller adds its own arguments. Node.js would run the edited file as a program.
    local function info()
      return vim.fn.exepath(conform.get_formatter_info('prettierd', bufnr).command)
    end
    assert.equals(launcher, info())
    start('prettierd')
    assert.equals(launcher, info())
  end)

  it('runs the launcher once after a stopped start', function()
    setup('prettierd')
    local stopped = { code = 1, stdout = '', stderr = '' }
    local direct, through_launcher = { { node, script } }, { { launcher, file } }
    assert.same(direct, format({ 'prettierd' }, stopped))
    assert.same(through_launcher, format({ 'prettierd' }, stopped))
    assert.same(direct, format({ 'prettierd' }, stopped))
    assert.same(through_launcher, format({ 'prettierd' }))
    assert.same(direct, format({ 'prettierd' }))
  end)

  it('stays direct after a syntax error in the file', function()
    setup('prettierd')
    local failed = { code = 1, stdout = '', stderr = 'SyntaxError: unexpected token' }
    for _ = 1, 2 do
      assert.same({ { node, script } }, format({ 'prettierd' }, failed))
    end
  end)

  it('keeps the launcher when a project changes the arguments', function()
    setup('prettierd')
    local override = conform.formatters.prettierd
    for _, change in ipairs({ { args = { '--own' } }, { append_args = { '--more' } } }) do
      conform.formatters.prettierd = vim.tbl_extend('force', override, change)
      local argv = start('prettierd')
      assert.equals(launcher, argv[1])
      assert.is_false(vim.tbl_contains(argv, script))
    end
  end)

  it('keeps the launcher when anything is not as expected', function()
    local npm = join(root, 'mason dir/packages/prettierd/node_modules/.bin/prettierd.cmd')
    local good = npm_launcher('..\\@fsouza\\prettierd\\bin\\prettierd')
    setup('prettierd')
    for label, text in pairs({
      ['node options'] = good:gsub('"%%_prog%%"  ', '"%%_prog%%" --flag '),
      ['another interpreter'] = good:gsub('_prog=node"', '_prog=bun"'),
      ['extra arguments'] = good:gsub('%%%*', '--flag %%*'),
      ['a variable in the path'] = good:gsub('fsouza', '%%X%%'),
      ['a missing script'] = good:gsub('fsouza', 'gone'),
      ['another launcher'] = '@echo off\r\nnode "%~dp0\\prettierd" %*\r\n',
      ['an empty file'] = '',
    }) do
      assert.is_not_equal(good, text, label)
      write(npm, text)
      assert.equals(launcher, start('prettierd')[1], label)
    end
    write(npm, good)
    node = write(join(root, 'nodejs', 'node.cmd'))
    assert.equals(launcher, start('prettierd')[1])
    node = ''
    assert.equals(launcher, start('prettierd')[1])
  end)

  it('leaves missing tools and unknown formatters to conform', function()
    vim.fn.delete(launcher)
    local before = conform.get_formatter_info('prettierd', bufnr)
    setup('prettierd', 'not_a_conform_formatter')
    assert.is_nil(conform.formatters.not_a_conform_formatter)
    assert.same(before, conform.get_formatter_info('prettierd', bufnr))
  end)
end)
