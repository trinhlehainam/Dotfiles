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
  local function has_library(client, path, root)
    root = root or client.root_dir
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
    h.write_file(h.join(root, 'lua', 'options.lua'), 'vim.o.number = true\n')
    local client = open(root, { "return { 'folke/snacks.nvim' }" })
    assert.is_true(loads(client, runtime))
    assert.is_false(has_library(client, annotations))
  end)

  it('scans an added workspace even when the same client serves both roots', function()
    local client, first = open(h.mktemp_root(base, 'plain'), { 'return {}' })
    local root = h.mktemp_root(base, 'added')
    h.write_file(h.join(root, 'lua', 'options.lua'), 'vim.o.number = true\n')
    vim.api.nvim_buf_call(first, function()
      vim.lsp.buf.add_workspace_folder(root)
    end)
    local second = vim.api.nvim_create_buf(false, true)
    buffers[#buffers + 1] = second
    vim.api.nvim_buf_set_name(second, h.join(root, 'main.lua'))
    vim.api.nvim_buf_set_lines(second, 0, -1, false, { 'return {}' })
    assert(vim.lsp.buf_attach_client(second, client.id))
    assert.is_true(vim.wait(2000, function()
      return has_library(client, runtime, root)
    end))
    assert.is_false(has_library(client, runtime))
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

  it('follows a linked config file', function()
    local root = h.mktemp_root(base, 'linked-file')
    local source = h.join(base, 'dotfiles', 'init.lua')
    h.write_file(source, 'vim.o.number = true\n')
    if not vim.uv.fs_symlink(source, h.join(root, 'init.lua')) then
      return pending('File links need extra rights on Windows')
    end
    assert.is_true(loads(open(root, { 'return {}' }), runtime))
  end)

  local function link_directory(target, path)
    local options = { dir = true, junction = vim.fn.has('win32') == 1 }
    assert(vim.uv.fs_symlink(target, path, options))
  end

  it('follows linked directories that lead back to themselves', function()
    local root = h.mktemp_root(base, 'linked-directory')
    local source = h.join(base, 'dotfiles', 'lua')
    h.write_file(h.join(source, 'plugins', 'editor.lua'), 'vim.o.number = true\n')
    link_directory(source, h.join(source, 'again'))
    link_directory(source, h.join(source, 'plugins', 'up'))
    link_directory(source, h.join(root, 'lua'))
    assert.is_true(loads(open(root, { 'return {}' }), runtime))
  end)

  local function scan(root)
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
    return found, client
  end

  it('does not read a Lua symlink to a named pipe', function()
    if vim.fn.has('win32') == 1 or vim.fn.executable('mkfifo') == 0 then
      return pending('Requires POSIX named pipes')
    end
    local root, pipe = h.mktemp_root(base, 'special'), h.join(base, 'pipe')
    vim.fn.system({ 'mkfifo', pipe })
    assert.equals(0, vim.v.shell_error)
    assert(vim.uv.fs_symlink(pipe, h.join(root, 'events.lua')))
    -- Feed a detectable value if a regression opens the pipe, so the worker cannot hang.
    local writer = vim.system({ 'sh', '-c', 'echo "vim.o.number = true" > "$1"', 'sh', pipe })
    local ok, found = pcall(scan, root)
    if not writer:is_closing() then
      writer:kill(9)
    end
    writer:wait()
    assert.is_true(ok, found)
    assert.is_false(found)
  end)

  it('does not count other words or vendored files as use of the runtime', function()
    local root = h.mktemp_root(base, 'unrelated')
    h.write_file(h.join(root, 'editor.lua'), 'return "nvim.exe"\n')
    h.write_file(h.join(root, 'notes.md'), 'vim.o.number\n')
    h.write_file(h.join(root, 'node_modules', 'pkg', 'init.lua'), 'vim.o.number = true\n')
    -- Following these links without end would use up the search's one second.
    link_directory(root, h.join(root, 'loop'))
    link_directory(root, h.join(root, 'second'))
    local started = vim.uv.hrtime()
    local found, client = scan(root)
    assert.is_false(found)
    assert.is_true(vim.uv.hrtime() - started < 9e8, 'The search did not end by itself')
    assert.is_false(has_library(client, runtime))
  end)

  describe('when lazydev internals change', function()
    local Workspace = require('lazydev.workspace')
    local original = { for_buf = Workspace.for_buf, add = Workspace.add }

    after_each(function()
      Workspace.for_buf, Workspace.add = original.for_buf, original.add
      -- Undo the fallback, which loads the runtime in every workspace.
      Workspace.global().library = {}
      plugin.config(plugin, plugin.opts)
      vim.wait(50)
    end)

    it('loads the runtime everywhere if the workspace lookup is gone', function()
      Workspace.for_buf = nil
      assert.is_true(loads(open(h.mktemp_root(base, 'no-lookup'), { 'return {}' }), runtime))
    end)

    it('loads the runtime everywhere if a library cannot be added', function()
      Workspace.add = function(self, path)
        assert(self.root == Workspace.GLOBAL or path == self.root, 'changed')
        return original.add(self, path)
      end
      local root = h.mktemp_root(base, 'no-add')
      h.write_file(h.join(root, 'init.lua'), 'vim.o.number = true\n')
      assert.is_true(loads(open(root, { 'return {}' }), runtime))
    end)
  end)

  -- Real blink.cmp needs Insert mode and a UI, so it runs in an embedded Neovim.
  describe('completion menu while the runtime loads', function()
    local channel

    local function child(code, ...)
      return vim.rpcrequest(channel, 'nvim_exec_lua', code, { ... })
    end

    local function menu_opens(timeout)
      return vim.wait(timeout or 2000, function()
        return child("return require('blink.cmp').is_visible() == true")
      end, 20)
    end

    before_each(function()
      channel = vim.fn.jobstart(
        { vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
        { rpc = true }
      )
      vim.rpcrequest(channel, 'nvim_ui_attach', 80, 24, {})
      vim.rpcrequest(channel, 'nvim_set_option_value', 'runtimepath', vim.o.runtimepath, {})
      child(
        [[
          local blink_dir, root = ...
          vim.opt.runtimepath:append(blink_dir)
          require('blink.cmp').setup({
            fuzzy = { implementation = 'lua' },
            sources = { default = { 'lsp' } },
          })
          local plugin = require('plugins.lazydev')
          plugin.config(plugin, plugin.opts)

          -- Like lua_ls, answer with the word itself until the types have loaded.
          _G.types_loaded, _G.requests = false, 0
          local function complete()
            _G.requests = _G.requests + 1
            return {
              isIncomplete = false,
              items = { { label = _G.types_loaded and 'api' or 'vim' } },
            }
          end
          vim.api.nvim_buf_set_name(0, root .. '/main.lua')
          vim.bo.filetype = 'lua'
          _G.client_id = vim.lsp.start({
            name = 'lua_ls',
            root_dir = root,
            cmd = function()
              return {
                request = function(method, _, callback)
                  vim.schedule(function()
                    callback(nil, method == 'initialize' and {
                      capabilities = { completionProvider = { triggerCharacters = { '.' } } },
                    } or method == 'textDocument/completion' and complete() or nil)
                  end)
                  return true, 1
                end,
                notify = function() return true end,
                is_closing = function() return false end,
                terminate = function() end,
              }
            end,
          })
          function _G.finish_work()
            vim.api.nvim_exec_autocmds('LspProgress', {
              pattern = 'end',
              data = { client_id = _G.client_id, params = { token = 1, value = { kind = 'end' } } },
            })
          end
        ]],
        vim.env.BLINK_CMP_DIR or (vim.fn.stdpath('data') .. '/lazy/blink.cmp'),
        h.mktemp_root(base, 'menu')
      )
      assert.is_true(vim.wait(2000, function()
        return child('return #vim.lsp.get_clients({ bufnr = 0 }) == 1')
      end, 20))
      for _, key in ipairs({ 'i', 'v', 'i', 'm', '.', 'a' }) do
        vim.rpcrequest(channel, 'nvim_input', key)
        vim.wait(30)
      end
      assert.is_true(vim.wait(2000, function()
        return child('return _G.requests > 0')
      end, 20))
      assert.is_false(menu_opens(100))
      child('_G.types_loaded = true')
    end)

    after_each(function()
      vim.fn.jobstop(channel)
    end)

    it('opens once the types have loaded and stays closed after the user closes it', function()
      child('_G.finish_work()')
      assert.is_true(menu_opens())
      vim.rpcrequest(channel, 'nvim_input', '<C-e>')
      assert.is_true(vim.wait(2000, function()
        return child("return not require('blink.cmp').is_visible()")
      end, 20))
      child('_G.finish_work()')
      assert.is_false(menu_opens(200))
    end)

    it('stays closed when the cursor has left the word or Insert mode has ended', function()
      vim.rpcrequest(channel, 'nvim_input', ' ')
      vim.wait(50)
      child('_G.finish_work()')
      assert.is_false(menu_opens(200))
      vim.rpcrequest(channel, 'nvim_input', '<BS><Esc>')
      vim.wait(50)
      child('_G.finish_work()')
      assert.is_false(menu_opens(200))
    end)

    it('stops asking when the server has nothing to offer', function()
      child('_G.types_loaded, _G.requests = false, 0')
      for _ = 1, 10 do
        child('_G.finish_work()')
        vim.wait(30)
      end
      local requests = child('return _G.requests')
      assert.is_true(requests > 0 and requests <= 5, requests)
    end)

    it('does nothing if blink.cmp cannot show the menu', function()
      child("require('blink.cmp').show = nil")
      assert.has_no.errors(function()
        child('_G.finish_work()')
      end)
      assert.equals('', child('return vim.v.errmsg'))
      assert.is_false(menu_opens(100))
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
