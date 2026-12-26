describe('reusing Laravel views and override signs', function()
  local runtimepath, root, cwd, app, nio, code, registrations

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(root .. '/' .. path), 'p')
    assert(vim.fn.writefile({ text or '' }, root .. '/' .. path) == 0)
  end

  -- Run every function at the same time and wait for all of them.
  local function run(...)
    local pending, results = select('#', ...), {}
    for index, callback in ipairs({ ... }) do
      nio.run(callback, function(ok, value)
        assert(ok, value)
        results[index] = value
        pending = pending - 1
      end)
    end
    assert(
      vim.wait(5000, function()
        return pending == 0
      end, 5),
      'Timed out'
    )
    return unpack(results)
  end

  local function views()
    local items = app('laravel.loaders.views_loader'):load()
    return vim.tbl_map(function(view)
      return view.key
    end, items)
  end

  local function signs()
    local buffer = vim.api.nvim_get_current_buf()
    app('override'):handle(buffer)
    local placed
    vim.wait(5000, function()
      placed = vim.fn.sign_getplaced(buffer, { group = 'laravel_overwrite' })[1].signs
      return #placed > 0
    end, 5)
    return placed[1].lnum
  end

  before_each(function()
    runtimepath, cwd = vim.o.runtimepath, vim.uv.cwd()
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    for _, path in ipairs({
      plugins .. '/laravel.nvim',
      vim.env.NIO_DIR or (plugins .. '/nvim-nio'),
    }) do
      assert.equals(1, vim.fn.isdirectory(path), 'Missing test plugin: ' .. path)
      vim.opt.runtimepath:append(path)
    end
    nio = require('nio')

    root = assert(vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ':h')))
      .. '/laravel-'
      .. vim.uv.hrtime()
    write('resources/views/welcome.blade.php')
    write('app/Post.php')
    write('app/Base.php')
    vim.cmd.cd(vim.fn.fnameescape(root))
    vim.cmd.enew()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '', '', '', '', '' })

    -- Stands in for PHP: reads the project and counts how often it starts.
    code = { views = 0, signs = 0, line = 3, files = { 'app/Post.php', 'app/Base.php' } }
    function code:fromTemplate()
      code.views = code.views + 1
      nio.sleep(20)
      local found = vim.fs.find(function(name)
        return name:match('%.blade%.php$')
      end, { path = root .. '/resources/views', limit = math.huge })
      return vim.tbl_map(function(path)
        path = vim.fs.relpath(root, path)
        return { key = path:match('^resources/views/(.*)%.blade'):gsub('/', '.'), path = path }
      end, found)
    end
    function code:run()
      code.signs = code.signs + 1
      nio.sleep(20)
      return { result = { { line = code.line } }, files = code.files }
    end

    package.loaded['laravel.core.app'] = nil
    app = require('laravel.core.app')
    app.container = require('laravel.core.container'):new()
    app:bind('laravel.services.code', code)
    app:bind('laravel.services.path', {
      get = function()
        return root .. '/resources/views'
      end,
    })
    app:bind('laravel.services.class', {
      get = function()
        return { fqn = 'App\\Post' }
      end,
    })
    app:bind('laravel.utils.log', { debug = function() end })
    registrations = #require('laravel.core.watcher').info().registrations
    require('features.laravel_reuse').register(app)
  end)

  after_each(function()
    vim.api.nvim_del_augroup_by_name('dotfiles-laravel-reuse')
    vim.cmd('silent! %bwipeout!')
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    vim.fn.delete(root, 'rf')
    vim.o.runtimepath = runtimepath
    package.loaded['laravel.core.app'] = nil
  end)

  it('lists the views once and leaves no file watcher', function()
    local first, second = run(views, views)
    assert.same({ 'welcome' }, first)
    assert.same(first, second)
    assert.same(first, run(views))
    assert.equals(1, code.views)
    assert.equals(registrations, #require('laravel.core.watcher').info().registrations)
  end)

  it('sees views created and deleted by other programs', function()
    run(views)
    write('resources/views/new/deep/page.blade.php')
    local found = run(views)
    table.sort(found)
    assert.same({ 'new.deep.page', 'welcome' }, found)

    vim.fn.delete(root .. '/resources/views/new/deep/page.blade.php')
    assert.same({ 'welcome' }, run(views))
    assert.equals(3, code.views)
  end)

  it('lists the views again when a view was added during the run', function()
    run(views, function()
      nio.sleep(10)
      write('resources/views/late.blade.php')
    end)
    assert.equals(2, #run(views))
  end)

  it('lists the views again after a save, a focus change or a cache flush', function()
    for _, event in ipairs({
      { 'BufWritePre', { pattern = 'config/view.php' } },
      { 'FocusGained', {} },
      { 'User', { pattern = 'laravel.events.cache_flushed' } },
    }) do
      run(views)
      local before = code.views
      vim.api.nvim_exec_autocmds(event[1], event[2])
      run(views)
      assert.equals(before + 1, code.views, event[1])
    end
  end)

  it('keeps override signs until a file behind the class changes', function()
    assert.equals(3, signs())
    assert.equals(3, signs())
    assert.equals(1, code.signs)

    code.line = 5
    write('app/Base.php', 'changed')
    assert.equals(5, signs())
    assert.equals(2, code.signs)
  end)

  it('asks for override signs every time when the files are unknown', function()
    code.files = nil
    signs()
    signs()
    assert.equals(2, code.signs)
  end)
end)
