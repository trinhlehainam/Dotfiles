local h = require('project_settings_harness')

local lazydev_dir = vim.env.LAZYDEV_DIR or (vim.fn.stdpath('data') .. '/lazy/lazydev.nvim')
assert(vim.fn.isdirectory(lazydev_dir) == 1, 'lazydev.nvim missing; set LAZYDEV_DIR')

describe('Lua workspace libraries', function()
  local runtime = vim.fs.normalize(assert(vim.uv.fs_realpath(vim.env.VIMRUNTIME))) .. '/lua'
  local annotations = 'codesettings.nvim/lua/codesettings/generated'
  local base, clients, buffers

  -- lazydev keeps state per client, and reloading it leaves callbacks behind. Set it up once.
  vim.opt.runtimepath:append(lazydev_dir)
  local plugin = require('plugins.lazydev')
  plugin.config(plugin, plugin.opts)
  assert(vim.wait(1000, function()
    return (pcall(vim.api.nvim_get_autocmds, { group = 'lazydev' }))
  end))

  before_each(function()
    base = h.new_base()
    clients, buffers = {}, {}
  end)

  after_each(function()
    for _, client in ipairs(clients) do
      client:stop(true)
    end
    for _, buf in ipairs(buffers) do
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    vim.fn.delete(base, 'rf')
  end)

  local function open(root, lines)
    local buf = vim.api.nvim_create_buf(false, true)
    buffers[#buffers + 1] = buf
    vim.api.nvim_buf_set_name(buf, h.join(root, 'main.lua'))
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local configured = false
    local id = assert(vim.lsp.start({
      name = 'lua_ls',
      root_dir = root,
      cmd = function(dispatchers)
        local closing = false
        return {
          request = function(method, _, callback)
            vim.schedule(function()
              callback(nil, method == 'initialize' and { capabilities = {} } or nil)
            end)
            return true, 1
          end,
          notify = function(method)
            configured = configured or method == 'workspace/didChangeConfiguration'
            return true
          end,
          is_closing = function()
            return closing
          end,
          terminate = function()
            closing = true
            dispatchers.on_exit(0, 0)
          end,
        }
      end,
    }, { bufnr = buf }))
    local client = assert(vim.lsp.get_client_by_id(id))
    clients[#clients + 1] = client
    assert.is_true(vim.wait(1000, function()
      return configured
    end))
    return client, buf
  end

  ---Whether lua_ls is told to load `path` when it asks for its settings.
  local function has_library(client, path)
    local root = client.root_dir
    local settings = client.handlers['workspace/configuration'](
      nil,
      { items = { { scopeUri = vim.uri_from_fname(root), section = 'Lua' } } },
      { client_id = client.id }
    )[1]
    return vim.iter(settings.workspace.library):any(function(library)
      return vim.endswith(library, path)
    end)
  end

  local function loads(client, path)
    return vim.wait(1000, function()
      return has_library(client, path)
    end)
  end

  it('leaves Neovim and settings types out of a plain Lua project', function()
    local client = open(h.mktemp_root(base, 'plain'), {
      '-- vim: ts=2 sw=2',
      'local editor = "nvim.exe"',
      'local lsp = require("server")',
      'return lsp.start(editor)',
    })
    assert.is_false(has_library(client, runtime))
    assert.is_false(has_library(client, annotations))
  end)

  it('loads the runtime when `vim.` is typed, only in that project', function()
    local other = open(h.mktemp_root(base, 'other'), { 'return {}' })
    local client, buf = open(h.mktemp_root(base, 'typing'), { 'return {}' })
    assert.is_false(has_library(client, runtime))

    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'vim.' })
    assert.is_true(loads(client, runtime))
    assert.is_false(has_library(other, runtime))
  end)

  it('loads the runtime for a config whose first open file does not use it', function()
    local root = h.mktemp_root(base, 'config')
    vim.fn.mkdir(h.join(root, 'lua'))
    local client = open(root, { "return { 'folke/snacks.nvim' }" })
    assert.is_true(loads(client, runtime))
    assert.is_false(has_library(client, annotations))
  end)

  it('loads the runtime when only an unopened file uses it', function()
    for name, content in pairs({
      ['init.lua'] = 'vim.o.number = true\n',
      ['.nvim.lua'] = 'vim.bo.expandtab = true\n',
      ['home/dot_config/nvim/lua/plugins/editor.lua'] = '---@param client vim.lsp.Client\n',
    }) do
      local root = h.mktemp_root(base, 'unopened-' .. name:gsub('%W', '-'))
      h.write_file(h.join(root, name), content)
      local client = open(root, { 'return {}' })
      assert.is_true(loads(client, runtime), name)
    end
  end)

  it('does not count other words or vendored files as use of the runtime', function()
    local root = h.mktemp_root(base, 'unrelated')
    h.write_file(h.join(root, 'editor.lua'), 'return "nvim.exe"\n')
    h.write_file(h.join(root, 'notes.md'), 'vim.o.number\n')
    h.write_file(h.join(root, 'node_modules', 'pkg', 'init.lua'), 'vim.o.number = true\n')
    local found
    local new_work = vim.uv.new_work
    vim.uv.new_work = function(work, done)
      return new_work(work, function(result)
        found = result
        done(result)
      end)
    end
    local ok, client = pcall(open, root, { 'return {}' })
    vim.uv.new_work = new_work
    assert.is_true(ok, client)
    assert.is_true(vim.wait(2000, function()
      return found ~= nil
    end))
    assert.is_false(found)
    assert.is_false(has_library(client, runtime))
  end)

  describe('completion menu while the runtime loads', function()
    local original, shown, client, buf

    before_each(function()
      original = { blink = package.loaded['blink.cmp'], mode = vim.fn.mode }
      shown = {}
      package.loaded['blink.cmp'] = {
        show = function(opts)
          shown[#shown + 1] = opts
        end,
      }
      -- Headless specs cannot stay in Insert mode while they wait.
      vim.fn.mode = function()
        return 'i'
      end
      client, buf = open(h.mktemp_root(base, 'menu'), { 'return {}', '' })
      vim.api.nvim_set_current_buf(buf)
    end)

    after_each(function()
      package.loaded['blink.cmp'], vim.fn.mode = original.blink, original.mode
      pcall(vim.api.nvim_del_augroup_by_name, 'dotfiles-lua-runtime-menu')
    end)

    local function type_line(text)
      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { text })
      vim.api.nvim_win_set_cursor(0, { 2, #text })
      vim.o.virtualedit = 'onemore'
      vim.api.nvim_win_set_cursor(0, { 2, #text })
      vim.o.virtualedit = ''
    end

    local function progress(kind)
      vim.api.nvim_exec_autocmds('LspProgress', {
        pattern = kind,
        data = { client_id = client.id, params = { token = 1, value = { kind = kind } } },
      })
    end

    local function load_runtime()
      type_line('vim.a')
      assert.is_true(loads(client, runtime))
      progress('begin')
    end

    it('asks again when the server finishes', function()
      load_runtime()
      assert.same({}, shown)
      progress('end')
      assert.same({ { providers = { 'lsp' } } }, shown)
    end)

    it('leaves a menu alone that opened in the meantime', function()
      load_runtime()
      vim.api.nvim_exec_autocmds('User', { pattern = 'BlinkCmpMenuOpen' })
      progress('end')
      assert.same({}, shown)
    end)

    it('does nothing after Insert mode ends', function()
      load_runtime()
      vim.api.nvim_exec_autocmds('InsertLeave', {})
      progress('end')
      assert.same({}, shown)
    end)

    it('does nothing once the cursor has left the word', function()
      load_runtime()
      type_line('vim.api, other')
      progress('end')
      assert.same({}, shown)
    end)

    it('does nothing for later work by the server', function()
      load_runtime()
      vim.api.nvim_exec_autocmds('User', { pattern = 'BlinkCmpMenuOpen' })
      progress('end')
      progress('begin')
      progress('end')
      assert.same({}, shown)
    end)
  end)

  it('loads generated settings types where an annotation names them', function()
    for index, line in ipairs({
      '---@type lsp.gopls',
      '---@param config? lsp.lua_ls',
      '---@type CodesettingsConfig',
    }) do
      local client = open(h.mktemp_root(base, 'typed-' .. index), { line })
      assert.is_true(loads(client, annotations), line)
    end
    local client = open(h.mktemp_root(base, 'client'), { '---@type vim.lsp.Client' })
    assert.is_false(has_library(client, annotations))
    assert.is_true(loads(client, runtime))
  end)

  it('loads WezTerm types for the wezterm module without the Neovim runtime', function()
    local client = open(h.mktemp_root(base, 'wezterm'), { "local wezterm = require('wezterm')" })
    assert.is_true(loads(client, 'wezterm-types'))
    assert.is_false(has_library(client, runtime))
  end)
end)
