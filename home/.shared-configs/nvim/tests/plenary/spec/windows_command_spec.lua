local join = vim.fs.joinpath
-- Fixture text from Mason's installer and npm's cmd-shim on Windows.
local header =
  '@ECHO off\nGOTO start\n:find_dp0\nSET dp0=%~dp0\nEXIT /b\n:start\nSETLOCAL\nCALL :find_dp0\n'
local function mason_link(target)
  return header
    .. '\nendLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & "%dp0%\\..\\packages\\'
    .. target
    .. '" %*'
end

describe('Windows formatter launchers', function()
  local conform = require('conform')
  local temp, root, bin, bufnr, exepath, formatters, original_format

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local file = assert(io.open(path, 'wb'))
    file:write(text or '')
    file:close()
    vim.uv.fs_chmod(path, 493)
    return path
  end

  before_each(function()
    temp = vim.fn.tempname()
    vim.fn.mkdir(temp, 'p')
    root = join(vim.fs.normalize(assert(vim.uv.fs_realpath(temp))), 'mason dir')
    bin = join(root, 'bin')
    bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(bufnr, join(root, 'project', 'a.lua'))
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'text' })
    original_format, formatters = conform.format, conform.formatters
    exepath = vim.fn.exepath
    vim.fn.exepath = function(name)
      if name == 'stylua' or name == 'rustywind' then
        return join(bin, name .. '.cmd')
      end
      return exepath(name)
    end
    conform.formatters = require('utils.windows_command').formatters(root)
  end)

  after_each(function()
    vim.fn.exepath = exepath
    conform.format, conform.formatters = original_format, formatters
    vim.api.nvim_buf_delete(bufnr, { force = true })
    vim.fn.delete(temp, 'rf')
  end)

  local function command(name)
    return vim.fs.normalize(conform.get_formatter_info(name, bufnr).command)
  end

  it('runs StyLua directly, preserving project arguments and modeline options', function()
    local program = write(join(root, 'packages', 'stylua', 'stylua.exe'))
    write(join(bin, 'stylua.cmd'), mason_link('stylua\\stylua.exe'))
    assert.equals(program, command('stylua'))
    conform.formatters.stylua.append_args = { '--custom' }
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'text', '-- vim: set textwidth=80:' })
    vim.api.nvim_set_current_buf(bufnr)
    vim.bo[bufnr].modeline, vim.bo[bufnr].textwidth = true, 100

    local started, system = {}, vim.system
    vim.system = function(argv, _, done)
      started = argv
      vim.schedule(function()
        done({ code = 0, stdout = 'text\n-- vim: set textwidth=80:\n', stderr = '' })
      end)
      return {}
    end
    local ok, err = pcall(conform.format, {
      bufnr = bufnr,
      formatters = { 'stylua' },
      timeout_ms = 5000,
    })
    vim.system = system
    assert(ok, err)
    assert.equals(program, vim.fs.normalize(started[1]))
    assert.equals('--custom', started[#started])
    assert.equals(100, vim.bo[bufnr].textwidth)
  end)

  it('checks both rustywind launchers and falls back if either changes', function()
    local modules = join(root, 'packages', 'rustywind', 'node_modules')
    local program = write(join(modules, 'rustywind', 'bin', 'rustywind.exe'))
    local link = mason_link('rustywind\\node_modules\\.bin\\rustywind.cmd')
    local first = write(join(bin, 'rustywind.cmd'), link)
    local launcher = header .. '"%dp0%\\..\\rustywind\\bin\\rustywind"   %*\n'
    local second = write(join(modules, '.bin', 'rustywind.cmd'), launcher:gsub('\n', '\r\n'))
    assert.equals(program, command('rustywind'))
    write(first, link .. ' --extra')
    assert.equals('rustywind', command('rustywind'))
    write(first, link)
    write(second, launcher .. 'echo custom')
    assert.equals('rustywind', command('rustywind'))
    write(second, launcher)
    vim.fn.delete(program)
    assert.equals('rustywind', command('rustywind'))
  end)

  it('leaves missing or modified launchers and other installations alone', function()
    local program = join(root, 'packages', 'stylua', 'stylua.exe')
    write(program)
    local launcher = join(bin, 'stylua.cmd')
    assert.equals('stylua', command('stylua'))
    for _, text in ipairs({
      '',
      '@echo off',
      mason_link('stylua\\other.exe'),
      string.rep('x', 8192),
    }) do
      write(launcher, text)
      assert.equals('stylua', command('stylua'))
    end
    write(launcher, mason_link('stylua\\stylua.exe'))
    vim.fn.exepath = function()
      return join(root, 'other', 'stylua.cmd')
    end
    assert.equals('stylua', command('stylua'))
    assert.equals(original_format, conform.format)
    assert.is_nil(conform.formatters.prettierd)
  end)
end)

describe('save timeouts', function()
  local conform, windows, buf
  local common = require('utils.common')
  before_each(function()
    conform, windows = package.loaded.conform, common.IS_WINDOWS
    buf = vim.api.nvim_create_buf(false, true)
  end)
  after_each(function()
    package.loaded.conform, common.IS_WINDOWS = conform, windows
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it('allows time for cold prettierd launches on Windows only', function()
    for _, win in ipairs({ false, true }) do
      common.IS_WINDOWS = win
      local options
      package.loaded.conform = {
        setup = function(opts)
          options = opts
        end,
      }
      dofile(vim.g.project_settings_test_repo_root .. '/lua/configs/plugins/conform.lua')
      local function limit(ft)
        vim.bo[buf].filetype = ft
        return options.format_on_save(buf).timeout_ms
      end
      assert.equals(win and 3000 or 500, limit('typescript'))
      assert.equals(win and 3000 or 500, limit('typescriptreact'))
      assert.equals(500, limit('lua'))
      assert.equals(3000, limit('cs'))
      assert.equals(3000, limit('blade'))
      assert.equals(win, options.formatters ~= nil)
    end
  end)
end)
