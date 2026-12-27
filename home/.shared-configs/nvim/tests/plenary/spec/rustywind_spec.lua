local join = vim.fs.joinpath
-- Stand-ins with the size of the real scripts. The spec maps them to the real hashes.
local WRAPPER = '#!/usr/bin/env node\n' .. (' '):rep(1965)
local GET_EXE = '// @ts-check\n' .. (' '):rep(2165)
local HASHES = {
  [WRAPPER] = 'e4af31fe7157393d2c33d87c247d540bcd971e3b8f4aaf371d0c467cdde9b2c7',
  [GET_EXE] = '03963b8a5b036a27b850cd0686328f3289fad8e87762dab163768573a8882b44',
}
local X64 = 'linux-x64-musl'

describe('rustywind command', function()
  local conform = require('conform')
  require('conform.runner') -- Reads the real system name while it loads.
  local root, modules, npm, formatters, system, machine
  local exepath, uname, executable = vim.fn.exepath, vim.uv.os_uname, vim.fn.executable
  local sha256, realpath, open = vim.fn.sha256, vim.uv.fs_realpath, io.open

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local file = assert(open(path, 'wb'))
    file:write(text or 'program')
    file:close()
    return path
  end

  ---@return string program
  local function install(name, parent)
    local dir = join(parent or join(npm, 'node_modules'), 'rustywind-' .. name)
    write(join(dir, 'package.json'), '{}')
    return write(join(dir, 'rustywind'))
  end

  local function command()
    return vim.fs.normalize(conform.get_formatter_info('rustywind').command)
  end

  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
    modules = join(root, 'mason [1]', 'packages', 'rustywind', 'node_modules')
    npm = join(modules, 'rustywind')
    write(join(npm, 'bin', 'rustywind'), WRAPPER)
    write(join(npm, 'get-exe.js'), GET_EXE)

    system, machine = 'Linux', 'x86_64'
    vim.uv.os_uname = function()
      return { sysname = system, machine = machine }
    end
    vim.fn.sha256 = function(text)
      return HASHES[text] or sha256(text)
    end
    vim.fn.exepath = function()
      return join(npm, 'bin', 'rustywind')
    end
    -- The lookup only runs on Linux and macOS. Let the spec run on a Windows host too.
    vim.uv.fs_realpath = function(path)
      local resolved = realpath(path)
      return resolved and vim.fs.normalize(resolved)
    end
    vim.fn.executable = function(path)
      local stat = vim.uv.fs_stat(path)
      return stat and stat.size > 0 and 1 or 0
    end

    formatters, conform.formatters = conform.formatters, {}
    package.loaded['configs.plugins.conform'] = nil
    require('plugins.conform').config()
  end)

  after_each(function()
    vim.fn.exepath, vim.uv.os_uname, vim.fn.executable = exepath, uname, executable
    vim.fn.sha256, vim.uv.fs_realpath, io.open = sha256, realpath, open
    conform.formatters = formatters
    vim.fn.delete(root, 'rf')
  end)

  for name, platform in pairs({
    [X64] = { 'Linux', 'x86_64' },
    ['darwin-arm64'] = { 'Darwin', 'arm64' },
    ['darwin-x64'] = { 'Darwin', 'x86_64' },
  }) do
    it('starts the ' .. name .. ' program that get-exe.js names', function()
      system, machine = platform[1], platform[2]
      assert.equals(install(name), command())
    end)
  end

  it('keeps the wrapper when only another package is installed', function()
    for _, name in ipairs({ 'linux-arm64-gnu', 'linux-helper', 'darwin-x64', 'linux-x64-musl-2' }) do
      install(name)
      assert.equals('rustywind', command())
    end
    assert.equals(install(X64), command())
  end)

  it('keeps the wrapper where get-exe.js has more to decide', function()
    for _, name in ipairs({ X64, 'linux-arm64-gnu', 'linux-arm-gnueabihf', 'win32-x64-msvc' }) do
      install(name)
    end
    for _, platform in ipairs({
      { 'Linux', 'aarch64' },
      { 'Linux', 'armv7l' },
      { 'Windows_NT', 'x86_64' },
      { 'FreeBSD', 'x86_64' },
    }) do
      system, machine = platform[1], platform[2]
      assert.equals('rustywind', command())
    end
  end)

  it('searches inside rustywind first, then beside it', function()
    local beside = install(X64, modules)
    assert.equals(beside, command())
    local inside = install(X64)
    assert.equals(inside, command())
    -- Node.js skips a folder without package.json, but not one without a program.
    vim.fn.delete(join(vim.fs.dirname(inside), 'package.json'))
    assert.equals(beside, command())
    install(X64)
    vim.fn.delete(inside)
    assert.equals('rustywind', command())
  end)

  it('keeps the wrapper when the program is not an executable file', function()
    local program = install(X64)
    write(program, '')
    assert.equals('rustywind', command())
    vim.fn.delete(program)
    vim.fn.mkdir(program)
    write(join(program, 'file'))
    assert.equals('rustywind', command())
  end)

  it('keeps the wrapper when one of its scripts is not the known one', function()
    install(X64)
    for path, text in pairs({ ['bin/rustywind'] = WRAPPER, ['get-exe.js'] = GET_EXE }) do
      write(join(npm, path), (text:gsub(' $', ';')))
      assert.equals('rustywind', command())
      write(join(npm, path), text .. ' ')
      assert.equals('rustywind', command())
      vim.fn.delete(join(npm, path))
      assert.equals('rustywind', command())
      write(join(npm, path), text)
    end
    assert.are_not.equals('rustywind', command())
  end)

  it('does not read a native program at the place of the wrapper', function()
    install(X64)
    local wrapper = write(join(npm, 'bin', 'rustywind'), ('\127ELF'):rep(500000))
    io.open = function(path, mode)
      assert.are_not.equals(wrapper, vim.fs.normalize(path))
      return open(path, mode)
    end
    assert.equals('rustywind', command())
  end)

  it('keeps the command outside npm and when it is missing', function()
    install(X64)
    vim.fn.exepath = function()
      return write(join(root, 'bin', 'rustywind'))
    end
    assert.equals('rustywind', command())
    vim.fn.exepath = function()
      return ''
    end
    assert.equals('rustywind', command())
  end)
end)
