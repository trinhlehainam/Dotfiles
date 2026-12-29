describe('Laravel view completion', function()
  local runtimepath, app, container

  before_each(function()
    runtimepath = vim.o.runtimepath
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    vim.opt.runtimepath:append(plugins .. '/laravel.nvim')
    vim.opt.runtimepath:append(vim.env.NIO_DIR or (plugins .. '/nvim-nio'))

    app = require('laravel.core.app')
    container = app.container
    app.container = require('laravel.core.container'):new()
    require('plugins.laravel').opts.user_providers[1].register(app)
  end)

  after_each(function()
    app.container = container
    vim.o.runtimepath = runtimepath
  end)

  it('sees changes on the next request without leaving a watcher per request', function()
    local views = {}
    app:bind('laravel.services.code', {
      fromTemplate = function(_, name)
        assert.equals('views', name)
        return views
      end,
    })
    app:bind('laravel.services.path', {
      get = function()
        return vim.fn.stdpath('data')
      end,
    })
    app:bind('laravel.utils.templates', {
      build = function(_, _, key)
        return key
      end,
    })
    local watcher = require('laravel.core.watcher')
    local registrations = #watcher.info().registrations
    local completion = require('laravel.extensions.completion')
    local function complete()
      local items, err = completion.resolve({ filetype = 'php', before = "view('" }, {
        is_active = function()
          return true
        end,
      })
      assert.is_nil(err)
      return vim.tbl_map(function(item)
        return item.insertText
      end, items)
    end

    assert.same({}, complete())
    views = { { key = 'welcome', path = 'welcome.blade.php' } }
    assert.same({ 'welcome' }, complete())
    views = {}
    assert.same({}, complete())
    assert.equals(registrations, #watcher.info().registrations)
  end)
end)
