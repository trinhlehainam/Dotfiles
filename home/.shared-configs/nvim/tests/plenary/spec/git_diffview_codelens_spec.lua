local codelens = require('utils.lsp_codelens')
local api = vim.api

describe('plugins.git Diffview CodeLens sync', function()
  local modules = { 'neogit', 'diffview', 'diffview.lib', 'plugins.git' }
  local original, buffers, hooks, current_view

  local function make_buf(path)
    local bufnr = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(bufnr, 'diffview://repo/1/' .. path)
    buffers[#buffers + 1] = bufnr
    return bufnr
  end

  local function make_view(bufnr)
    local view = { bufnr = bufnr, listeners = {} }
    view.cur_layout = {
      get_main_win = function()
        return { file = { bufnr = view.bufnr } }
      end,
    }
    view.emitter = {
      on = function(_, event, callback)
        assert.equals('file_open_post', event)
        view.listeners[#view.listeners + 1] = callback
      end,
    }
    return view
  end

  before_each(function()
    original, buffers = {}, {}
    for _, name in ipairs(modules) do
      original[name] = package.loaded[name]
    end
    package.loaded['plugins.git'] = nil
    package.loaded.neogit = { setup = function() end }
    package.loaded.diffview = {
      setup = function(config)
        hooks = config.hooks
      end,
    }
    package.loaded['diffview.lib'] = {
      get_current_view = function()
        return current_view
      end,
    }
    require('plugins.git')[1].config()
  end)

  after_each(function()
    for _, bufnr in ipairs(buffers) do
      codelens.detach_all(bufnr)
      vim.lsp.codelens.enable(false, { bufnr = bufnr })
      api.nvim_buf_delete(bufnr, { force = true })
    end
    for _, name in ipairs(modules) do
      package.loaded[name] = original[name]
    end
  end)

  it('transfers EOL ownership across files and tabs, leaving other owners intact', function()
    local first, next_file, other_tab = make_buf('first'), make_buf('next'), make_buf('other')
    vim.lsp.codelens.enable(true, { bufnr = first })
    local view, other = make_view(first), make_view(other_tab)
    current_view = view
    hooks.view_opened(view)
    assert.is_true(codelens.is_active(first))
    assert.is_false(vim.lsp.codelens.is_enabled({ bufnr = first }))

    hooks.view_opened(view)
    assert.equals(1, #view.listeners)
    view.bufnr = next_file
    view.listeners[1]()
    assert.is_false(codelens.is_active(first))
    assert.is_true(vim.lsp.codelens.is_enabled({ bufnr = first }))
    assert.is_true(codelens.is_active(next_file))

    codelens.set_context(next_file, 'gitsigns_blame', 'eol')
    hooks.view_leave()
    assert.is_true(codelens.is_active(next_file))
    codelens.clear_context(next_file, 'gitsigns_blame')
    assert.is_false(codelens.is_active(next_file))

    current_view = other
    hooks.view_opened(other)
    assert.equals(1, #other.listeners)
    assert.is_true(codelens.is_active(other_tab))
    hooks.view_leave()
    assert.is_false(codelens.is_active(other_tab))

    current_view = view
    view.bufnr = first
    hooks.view_enter(view)
    assert.is_true(codelens.is_active(first))
    assert.equals(1, #view.listeners)
    hooks.view_closed(view)
    assert.is_false(codelens.is_active(first))
    assert.is_true(vim.lsp.codelens.is_enabled({ bufnr = first }))
  end)
end)
