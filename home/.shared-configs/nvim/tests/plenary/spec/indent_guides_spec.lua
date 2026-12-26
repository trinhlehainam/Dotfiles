describe('indent guides while typing', function()
  local path = vim.env.INDENT_BLANKLINE_DIR
    or (vim.fn.stdpath('data') .. '/lazy/indent-blankline.nvim')
  assert(vim.fn.isdirectory(path) == 1, 'indent-blankline.nvim missing; set INDENT_BLANKLINE_DIR')
  local child

  local function lua(code, ...)
    return vim.rpcrequest(child, 'nvim_exec_lua', code, { ... })
  end

  -- Counts refreshes within 50 ms, well before the 200 ms pause that ends typing.
  local function refreshes_after(keys)
    lua('_G.refreshes = 0')
    vim.rpcrequest(child, 'nvim_input', keys)
    vim.wait(50)
    return lua('return _G.refreshes')
  end

  local function wait_for_refresh()
    return vim.wait(2000, function()
      return lua('return _G.refreshes') > 0
    end, 10)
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
        local plugin = require('plugins.indent-blankline')
        plugin.config(plugin, plugin.opts)
        local ibl = require('ibl')
        local refresh = ibl.refresh
        ibl.refresh = function(...)
          _G.refreshes = (_G.refreshes or 0) + 1
          return refresh(...)
        end
        vim.bo.filetype = 'text'
        vim.bo.shiftwidth = 2
        vim.bo.expandtab = true
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', '  b', '    c', '  d' })
        vim.api.nvim_win_set_cursor(0, { 3, 4 })
      ]],
      vim.g.project_settings_test_repo_root,
      path
    )
    vim.rpcrequest(child, 'nvim_input', 'A')
    vim.wait(500)
    assert.equal('i', lua('return vim.fn.mode()'))
  end)

  after_each(function()
    vim.fn.jobstop(child)
  end)

  it('waits for a pause when the character stays within the line', function()
    assert.equal(0, refreshes_after('x'))
    assert.equal(0, refreshes_after('y'))
    assert.is_true(wait_for_refresh())
  end)

  for name, keys in pairs({
    ['a new line'] = '<CR>',
    ['a new indent'] = '<C-t>',
    ['another line'] = '<Up>',
    ['leaving Insert mode'] = '<Esc>',
  }) do
    it('refreshes at once for ' .. name, function()
      assert.is_true(refreshes_after(keys) > 0)
    end)
  end
end)
