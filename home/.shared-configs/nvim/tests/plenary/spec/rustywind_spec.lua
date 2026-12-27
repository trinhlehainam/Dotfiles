local join = vim.fs.joinpath
local WRAPPER = '#!/usr/bin/env node\n'
local WRAPPER_SHA256 = 'e4af31fe7157393d2c33d87c247d540bcd971e3b8f4aaf371d0c467cdde9b2c7'

describe('rustywind command', function()
  local conform = require('conform')
  require('conform.runner') -- Reads the real system name while it loads.
  local root, modules, npm, formatters, system
  local exepath, uname, executable = vim.fn.exepath, vim.uv.os_uname, vim.fn.executable
  local sha256, realpath = vim.fn.sha256, vim.uv.fs_realpath

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local file = assert(io.open(path, 'wb'))
    file:write(text or 'program')
    file:close()
    return path
  end

  local function platform_package(name, parent)
    return write(join(parent or join(npm, 'node_modules'), 'rustywind-' .. name, 'rustywind'))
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
    vim.fn.sha256 = function(text)
      return text == WRAPPER and WRAPPER_SHA256 or sha256(text)
    end

    system = 'Linux'
    vim.uv.os_uname = function()
      return { sysname = system }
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
    vim.fn.sha256, vim.uv.fs_realpath = sha256, realpath
    conform.formatters = formatters
    vim.fn.delete(root, 'rf')
  end)

  for name, sysname in pairs({
    ['linux-x64-musl'] = 'Linux',
    ['linux-arm64-gnu'] = 'Linux',
    ['darwin-arm64'] = 'Darwin',
  }) do
    it('starts the installed ' .. name .. ' program', function()
      system = sysname
      assert.equals(platform_package(name), command())
    end)
  end

  it('finds a platform package beside rustywind', function()
    assert.equals(platform_package('linux-x64-musl', modules), command())
  end)

  it('follows an update that replaces the package', function()
    local program = platform_package('linux-x64-musl')
    assert.equals(program, command())
    vim.fn.delete(vim.fs.dirname(program), 'rf')
    assert.equals('rustywind', command())
    assert.equals(platform_package('linux-x64-musl', modules), command())
  end)

  it('keeps the wrapper when it is not the known one', function()
    platform_package('linux-x64-musl')
    write(join(npm, 'bin', 'rustywind'), WRAPPER .. '// changed\n')
    assert.equals('rustywind', command())
    write(join(npm, 'bin', 'rustywind'), '\127ELF\0\1')
    assert.equals('rustywind', command())
  end)

  it('keeps the wrapper when the choice is not clear', function()
    assert.equals('rustywind', command())
    platform_package('linux-arm64-gnu')
    platform_package('linux-arm64-musl')
    assert.equals('rustywind', command())
  end)

  it('keeps the wrapper when the program is for another system or cannot run', function()
    local program = platform_package('darwin-arm64')
    assert.equals('rustywind', command())
    system = 'Darwin'
    assert.equals(program, command())
    write(program, '')
    assert.equals('rustywind', command())
  end)

  it('keeps the command on Windows, outside npm and when it is missing', function()
    platform_package('linux-x64-musl')
    system = 'Windows_NT'
    assert.equals('rustywind', command())
    system = 'Linux'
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
