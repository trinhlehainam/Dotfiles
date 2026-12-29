describe('Blink project completion', function()
  local modules = {
    'blink.cmp.config',
    'blink.cmp.sources.lib',
    'blink.cmp.sources.lib.queue',
    'blink.cmp.sources.lib.tree',
    'blink.cmp.sources.lsp',
    'easy-dotnet.completion.blink',
    'easy-dotnet.rpc.rpc',
  }
  local saved, runtimepath, original_buf, buf, sources

  before_each(function()
    saved = {}
    for _, name in ipairs(modules) do
      saved[name] = package.loaded[name]
      package.loaded[name] = nil
    end
    runtimepath = vim.o.runtimepath
    original_buf = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    vim.opt.runtimepath:append(vim.env.BLINK_CMP_DIR or (plugins .. '/blink.cmp'))
    vim.opt.runtimepath:append(vim.env.EASY_DOTNET_DIR or (plugins .. '/easy-dotnet.nvim'))
    local blink = vim.iter(require('plugins.blink')):find(function(spec)
      return spec[1] == 'saghen/blink.cmp'
    end)
    assert.is_table(blink, 'Missing saghen/blink.cmp spec')
    require('blink.cmp.config').merge_with(blink.opts)
    sources = require('blink.cmp.sources.lib')
  end)

  after_each(function()
    vim.api.nvim_set_current_buf(original_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.o.runtimepath = runtimepath
    for _, name in ipairs(modules) do
      package.loaded[name] = saved[name]
    end
  end)

  it('keeps the Dotnet source unloaded for unrelated files and ProjX projects', function()
    for _, name in ipairs({
      'notes.txt',
      'init.lua',
      'pom.xml',
      'Example.csproj',
      'Directory.Build.props',
      'Directory.Packages.props',
    }) do
      vim.api.nvim_buf_set_name(buf, name)
      vim.bo.filetype = name:match('%.props$') and 'xml' or vim.filetype.match({ filename = name })
      local ids = sources.get_enabled_provider_ids('default')
      assert.is_false(vim.tbl_contains(ids, 'easy-dotnet'))
      for _, id in ipairs({ 'lazydev', 'lsp', 'path', 'snippets' }) do
        assert.is_true(vim.tbl_contains(ids, id), name .. ' is missing ' .. id)
      end
    end
    assert.is_nil(package.loaded['easy-dotnet.completion.blink'])
  end)

  -- Exercise the real Blink provider with only the NuGet transport replaced.
  ---@param filename string
  ---@param line string
  ---@param nuget table
  ---@return blink.cmp.CompletionItem[]
  local function complete_project(filename, line, nuget)
    vim.api.nvim_buf_set_name(buf, filename)
    vim.bo.filetype = vim.filetype.match({ filename = filename })
    package.loaded['easy-dotnet.rpc.rpc'] = {
      global_rpc_client = {
        initialize = function(_, callback)
          callback()
        end,
        nuget = nuget,
      },
    }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line .. '" />' })
    vim.api.nvim_win_set_cursor(0, { 1, #line })
    local items
    sources.get_provider_by_id('easy-dotnet'):get_completions({
      id = 1,
      bufnr = buf,
      line = line,
      cursor = { 1, #line },
      bounds = { start_col = 1, length = #line },
      trigger = { initial_kind = 'manual' },
    }, function(result)
      items = result
    end)
    return items
  end

  for _, filename in ipairs({ 'Example.fsproj', 'Example.vbproj' }) do
    it('preserves default sources with Dotnet completion in ' .. filename, function()
      vim.api.nvim_buf_set_name(buf, filename)
      vim.bo.filetype = vim.filetype.match({ filename = filename })
      assert.equals('xml', vim.bo.filetype)
      local ids = sources.get_enabled_provider_ids('default')
      for _, id in ipairs({ 'easy-dotnet', 'lazydev', 'lsp', 'path', 'snippets' }) do
        assert.is_true(vim.tbl_contains(ids, id), filename .. ' is missing ' .. id)
      end
      assert.is_true(sources.get_provider_by_id('easy-dotnet'):enabled())
    end)
  end

  it('returns NuGet package names in Example.fsproj detected as XML', function()
    local items = complete_project('Example.fsproj', '<PackageReference Include="Newt', {
      nuget_search = function(_, term, _, callback)
        assert.equals('Newt', term)
        callback({ { id = 'Newtonsoft.Json', source = 'nuget.org' } })
        return { cancel = function() end }
      end,
    })
    assert.equals('Newtonsoft.Json', items[1].insertText)
    assert.equals('easy-dotnet', items[1].source_id)
  end)

  it('returns NuGet versions in Example.vbproj detected as XML', function()
    local line = '<PackageReference Include="Newtonsoft.Json" Version="13.'
    local items = complete_project('Example.vbproj', line, {
      nuget_get_package_versions = function(_, name, _, _, callback)
        assert.equals('Newtonsoft.Json', name)
        callback({ '13.0.3' })
        return { cancel = function() end }
      end,
    })
    assert.equals('13.0.3', items[1].insertText)
    assert.equals('easy-dotnet', items[1].source_id)
  end)

  -- blink keeps one context id for a whole link and holds newer text until the running request ends.
  it('searches an Obsidian link once through the real blink queue', function()
    local searches, menus = {}, {}
    package.loaded['blink.cmp.sources.lsp'] = {
      new = function()
        return {
          get_completions = function(_, context, callback)
            searches[#searches + 1] = context.line
            callback({
              is_incomplete_forward = true,
              is_incomplete_backward = true,
              items = { { label = context.line } },
            })
          end,
        }
      end,
    }
    local queue = require('blink.cmp.sources.lib.queue').new({ id = 1 }, function(context)
      menus[#menus + 1] = context.line
    end)
    local function type_text(line)
      vim.api.nvim_set_current_line(line .. ' ')
      vim.api.nvim_win_set_cursor(0, { 1, #line })
      queue:get_completions({
        id = 1,
        bufnr = buf,
        line = line,
        cursor = { 1, #line },
        bounds = { start_col = 3, length = #line - 2 },
        trigger = { initial_kind = 'keyword' },
        providers = { 'lsp' },
      })
    end

    type_text('plain')
    assert.same({ 'plain' }, searches)

    vim.b.obsidian_buffer = true
    for _, line in ipairs({ '[[b', '[[bu', '[[bud' }) do
      type_text(line)
    end
    assert.is_true(vim.wait(5000, function()
      return menus[#menus] == '[[bud'
    end, 10))
    queue:destroy()
    assert.same({ 'plain', '[[bud' }, searches)
  end)

  describe('dismissing a visible Obsidian completion', function()
    local channel

    local function child(code)
      return vim.rpcrequest(channel, 'nvim_exec_lua', code, {})
    end

    after_each(function()
      vim.fn.jobstop(channel)
    end)

    it('cancels the pending search without leaving insert mode', function()
      channel = vim.fn.jobstart(
        { vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
        { rpc = true }
      )
      vim.rpcrequest(channel, 'nvim_ui_attach', 80, 24, {})
      vim.rpcrequest(channel, 'nvim_set_option_value', 'runtimepath', vim.o.runtimepath, {})
      child([[
        local cmp = require('blink.cmp')
        _G.searches = {}
        package.loaded['blink.cmp.sources.lsp'] = {
          new = function()
            return {
              get_completions = function(_, context, callback)
                table.insert(_G.searches, context.line)
                callback({
                  is_incomplete_forward = true,
                  is_incomplete_backward = true,
                  items = { { label = 'Budget' } },
                })
              end,
            }
          end,
        }
        cmp.setup({
          fuzzy = { implementation = 'lua' },
          sources = {
            default = { 'lsp' },
            providers = { lsp = { override = {
              get_completions = function(source, context, callback)
                local cancel = require('utils.obsidian').complete_after_pause(source, context, callback)
                if context.line == '[[bud' then
                  vim.schedule(function() _G.dismissed = cmp.cancel() end)
                end
                return cancel
              end,
            } } },
          },
        })
        vim.b.obsidian_buffer = true
        vim.api.nvim_set_current_line('[[b')
      ]])
      vim.rpcrequest(channel, 'nvim_input', 'A')
      assert.is_true(vim.wait(2000, function()
        return child("return vim.fn.mode() == 'i'")
      end, 20))
      vim.rpcrequest(channel, 'nvim_input', 'u')
      assert.is_true(vim.wait(4000, function()
        return child("return require('blink.cmp').is_visible()")
      end, 20))
      vim.rpcrequest(channel, 'nvim_input', 'd')
      assert.is_true(vim.wait(2000, function()
        return child("return _G.dismissed and not require('blink.cmp').is_visible()")
      end, 20))
      vim.wait(500)
      assert.equals('i', child('return vim.fn.mode()'))
      assert.equals('[[bud', child('return vim.api.nvim_get_current_line()'))
      assert.same({ '[[bu' }, child('return _G.searches'))
      vim.rpcrequest(channel, 'nvim_input', 'g')
      assert.is_true(vim.wait(4000, function()
        return child("return _G.searches[2] == '[[budg'")
      end, 20))
    end)
  end)
end)
