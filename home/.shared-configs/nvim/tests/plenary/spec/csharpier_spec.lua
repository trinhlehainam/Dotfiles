local join = vim.fs.joinpath
local LOCAL = { 'dotnet', 'csharpier', 'format', '--stdin-path' }
local OWN = { 'csharpier', 'format', '--stdin-path' }

describe('csharpier command', function()
  local conform = require('conform')
  local runner = require('conform.runner')
  local root, original_cwd, bufnr, formatters, checks, check_code, programs
  local executable, system, hrtime = vim.fn.executable, vim.system, vim.uv.hrtime
  local elapsed

  local function manifest(path, command, is_root)
    path = join(root, path)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile({
      vim.json.encode({
        version = 1,
        isRoot = is_root or false,
        tools = { [command] = { version = '1.2.6', commands = { command } } },
      }),
    }, path)
  end

  ---The arguments that Conform would run, without the file name.
  local function command()
    local config = assert(conform.get_formatter_config('csharpier', bufnr))
    local cmd = runner.build_cmd('csharpier', runner.build_context(bufnr, config), config)
    assert.equals('A.cs', vim.fs.basename(table.remove(cmd)))
    cmd[1] = vim.fs.basename(cmd[1])
    return cmd
  end

  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(join(root, 'src', 'deep'), 'p')
    root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
    original_cwd = vim.fn.getcwd()
    vim.fn.chdir(join(root, 'src'))
    bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(bufnr, join(root, 'src', 'deep', 'A.cs'))

    checks, check_code, programs = 0, 0, { dotnet = true, csharpier = true }
    vim.fn.executable = function(name)
      return programs[name] and 1 or 0
    end
    vim.system = function(cmd)
      assert.same({ 'dotnet', 'csharpier', '--version' }, cmd)
      checks = checks + 1
      return {
        wait = function()
          return { code = check_code }
        end,
      }
    end

    formatters, conform.formatters = conform.formatters, {}
    package.loaded['conform.formatters.csharpier'] = nil
    package.loaded['configs.plugins.conform'] = nil
    package.loaded['utils.csharpier'] = nil
    elapsed = 0
    vim.uv.hrtime = function()
      return hrtime() + elapsed
    end
    require('plugins.conform').config()
  end)

  after_each(function()
    vim.fn.executable, vim.system, vim.uv.hrtime = executable, system, hrtime
    conform.formatters = formatters
    package.loaded['conform.formatters.csharpier'] = nil
    vim.fn.chdir(original_cwd)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    vim.fn.delete(root, 'rf')
  end)

  it('does not start dotnet where no tool manifest names csharpier', function()
    assert.same(OWN, command())
    manifest('dotnet-tools.json', 'dotnet-ef')
    elapsed = 2e9
    assert.same(OWN, command())
    assert.equals(0, checks)
  end)

  for _, path in ipairs({
    'src/.config/dotnet-tools.json',
    'src/dotnet-tools.json',
    '.config/dotnet-tools.json',
    'dotnet-tools.json',
  }) do
    it('uses a restored tool from ' .. path, function()
      manifest(path, 'csharpier')
      assert.same(LOCAL, command())
      assert.same(LOCAL, command())
      assert.equals(1, checks)
    end)
  end

  it('keeps the csharpier program when the manifest tool is not restored', function()
    check_code = 1
    manifest('dotnet-tools.json', 'csharpier')
    assert.same(OWN, command())
    assert.equals(1, checks)
  end)

  it('lets dotnet decide when a nearer manifest is marked as root', function()
    check_code = 1
    manifest('dotnet-tools.json', 'csharpier')
    manifest('src/dotnet-tools.json', 'dotnet-ef', true)
    assert.same(OWN, command())
    assert.equals(1, checks)
  end)

  it('asks dotnet about the command name of older versions', function()
    manifest('dotnet-tools.json', 'dotnet-csharpier')
    assert.same(LOCAL, command())
  end)

  it('asks dotnet when dotnet-csharpier is on PATH', function()
    programs['dotnet-csharpier'] = true
    assert.same(LOCAL, command())
  end)

  it('notices a manifest that is added later', function()
    assert.same(OWN, command())
    manifest('dotnet-tools.json', 'csharpier')
    elapsed = 2e9
    assert.same(LOCAL, command())
  end)

  it('searches from the working directory, where dotnet starts', function()
    manifest('src/deep/dotnet-tools.json', 'csharpier')
    assert.same(OWN, command())
    vim.fn.chdir(join(root, 'src', 'deep'))
    assert.same(LOCAL, command())
  end)

  it('searches once for the several questions of one save', function()
    local stat, count = vim.uv.fs_stat, 0
    vim.uv.fs_stat = function(...)
      count = count + 1
      return stat(...)
    end
    command()
    local first = count
    command()
    vim.uv.fs_stat = stat
    assert.is_true(first > 0)
    assert.equals(first, count)
  end)

  describe('with an unusual manifest', function()
    local open, stat = io.open, vim.uv.fs_stat
    local path, opened

    before_each(function()
      path = join(root, 'dotnet-tools.json')
      opened = false
      io.open = function(name, mode)
        if vim.fs.basename(name) == 'dotnet-tools.json' then
          opened = true
          return nil, 'Opening a pipe would block here', 11
        end
        return open(name, mode)
      end
    end)

    after_each(function()
      io.open, vim.uv.fs_stat = open, stat
    end)

    local function fifo(target)
      if vim.fn.has('win32') == 1 then
        return false
      end
      assert.equals(0, system({ 'mkfifo', target }):wait().code)
      return true
    end

    it('lets dotnet decide without opening a pipe', function()
      if fifo(path) then
        assert.same(LOCAL, command())
        assert.is_false(opened)
      end
    end)

    it('lets dotnet decide without opening a link to a pipe', function()
      if fifo(join(root, 'pipe')) then
        assert(vim.uv.fs_symlink(join(root, 'pipe'), path))
        assert.same(LOCAL, command())
        assert.is_false(opened)
      end
    end)

    it('lets dotnet decide without opening a directory', function()
      vim.fn.mkdir(path)
      assert.same(LOCAL, command())
      assert.is_false(opened)
    end)

    it('lets dotnet decide without opening a huge file', function()
      local file = assert(open(path, 'wb'))
      file:write('{}', (' '):rep(1024 * 1024))
      file:close()
      assert.same(LOCAL, command())
      assert.is_false(opened)
    end)

    it('lets dotnet decide when a manifest cannot be opened or examined', function()
      manifest('dotnet-tools.json', 'dotnet-ef')
      assert.same(LOCAL, command())
      assert.is_true(opened)
      io.open, elapsed = open, 2e9
      assert.same(OWN, command())
      vim.uv.fs_stat = function(name)
        if vim.fs.basename(name) == 'dotnet-tools.json' then
          return nil, 'EACCES: permission denied', 'EACCES'
        end
        return stat(name)
      end
      elapsed = 4e9
      assert.same(LOCAL, command())
    end)

    it('does not look at manifests without dotnet', function()
      programs.dotnet, programs['dotnet-csharpier'] = nil, true
      if fifo(path) then
        assert.same(OWN, command())
        assert.is_false(opened)
        assert.equals(0, checks)
      end
    end)
  end)

  for name, text in pairs({
    ['an escaped name'] = [[{ "tools": { "csharp\u0069er": {} } }]],
    ['invalid JSON'] = '{ "tools": ',
    ['no text'] = '',
  }) do
    it('lets dotnet decide about ' .. name, function()
      local file = assert(io.open(join(root, 'dotnet-tools.json'), 'wb'))
      file:write(text)
      file:close()
      assert.same(LOCAL, command())
    end)
  end

  it('works without dotnet', function()
    programs.dotnet = nil
    manifest('dotnet-tools.json', 'csharpier')
    assert.same(OWN, command())
    assert.equals(0, checks)
  end)
end)
