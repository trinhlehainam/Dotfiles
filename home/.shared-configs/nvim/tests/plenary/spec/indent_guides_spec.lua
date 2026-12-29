describe('indent guides while typing', function()
  local override = vim.env.INDENT_BLANKLINE_DIR
  local path = override and override ~= '' and vim.fs.abspath(override)
    or vim.fn.stdpath('data') .. '/lazy/indent-blankline.nvim'
  assert(vim.fn.isdirectory(path) == 1, 'indent-blankline.nvim missing; set INDENT_BLANKLINE_DIR')
  local child

  local function lua(code, ...)
    return vim.rpcrequest(child, 'nvim_exec_lua', code, { ... })
  end

  local function wait_for(message, condition)
    assert(vim.wait(10000, condition, 5), 'Timed out waiting for ' .. message)
  end

  local function state()
    return lua([[return {
      vim.fn.mode(),
      vim.api.nvim_win_get_cursor(0),
      vim.b.changedtick,
    }]])
  end

  -- Neovim runs the cursor and text autocommands before it answers a request that can see the
  -- effect of the keys. Returns the buffers refreshed without the timer.
  local function press(keys)
    local before = state()
    lua('_G.refreshed = {}')
    vim.rpcrequest(child, 'nvim_input', keys)
    wait_for('the effect of ' .. keys, function()
      return not vim.deep_equal(state(), before)
    end)
    return lua('return _G.refreshed')
  end

  local function is_waiting()
    return lua('return _G.timer.callback ~= nil')
  end

  -- Ends the typing pause without depending on the clock.
  local function fire_timer()
    lua([[
      _G.refreshed = {}
      local callback = _G.timer.callback
      _G.timer.callback = nil
      callback()
    ]])
    wait_for('the delayed refresh', function()
      return #lua('return _G.refreshed') > 0
    end)
    return lua('return _G.refreshed')
  end

  before_each(function()
    child = vim.fn.jobstart(
      { vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
      { rpc = true }
    )
    lua(
      [[
        local root, path = ...
        vim.opt.runtimepath:prepend({ root, path })
        _G.refreshed = {}
        require('ibl').debounced_refresh = function(bufnr)
          table.insert(_G.refreshed, bufnr)
        end
        _G.timer = {
          start = function(self, _, _, callback)
            self.callback = callback
          end,
          stop = function(self)
            self.callback = nil
          end,
        }
        local new_timer = vim.uv.new_timer
        vim.uv.new_timer = function()
          return _G.timer
        end
        local plugin = require('plugins.indent-blankline')
        plugin.config(plugin, plugin.opts)
        vim.uv.new_timer = new_timer

        vim.o.shiftwidth = 2
        vim.o.expandtab = true
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', '  b', '    c', '  d' })
        vim.api.nvim_win_set_cursor(0, { 3, 4 })
      ]],
      vim.g.project_settings_test_repo_root,
      path
    )
    press('A')
  end)

  after_each(function()
    vim.fn.jobstop(child)
  end)

  it('waits for a pause when the character stays within the line', function()
    assert.same({}, press('x'))
    assert.same({}, press('y'))
    assert.same({ lua('return vim.api.nvim_get_current_buf()') }, fire_timer())
  end)

  for name, keys in pairs({
    ['a new line'] = '<CR>',
    ['a new indent'] = '<C-t>',
    ['another line'] = '<Up>',
    ['leaving Insert mode'] = '<Esc>',
  }) do
    it('refreshes at once for ' .. name, function()
      assert.is_true(#press(keys) > 0)
    end)
  end

  it('does not refresh again after leaving Insert mode', function()
    press('x')
    assert.is_true(is_waiting())
    assert.is_true(#press('<Esc>') > 0)
    assert.is_false(is_waiting())
  end)

  it('keeps the waiting refresh when typing moves to another buffer', function()
    local first = lua('return vim.api.nvim_get_current_buf()')
    local second = lua([[
      local bufnr = vim.api.nvim_create_buf(true, false)
      _G.window = vim.api.nvim_open_win(bufnr, false, { split = 'right' })
      return bufnr
    ]])
    press('x')
    lua('vim.api.nvim_set_current_win(_G.window)')
    -- The first character fills a blank line, which refreshes the second buffer at once.
    local refreshed = press('y')
    vim.list_extend(refreshed, press('z'))
    vim.list_extend(refreshed, fire_timer())
    assert.is_true(vim.list_contains(refreshed, first))
    assert.equal(second, refreshed[#refreshed])
  end)
end)
