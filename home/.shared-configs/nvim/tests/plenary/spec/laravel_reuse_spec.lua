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
    vim.fn.mkdir(root .. '/Modules/Blog/views', 'p')
    write('app/Post.php')
    write('app/Base.php')
    vim.cmd.cd(vim.fn.fnameescape(root))
    vim.cmd.enew()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '', '', '', '', '' })

    -- Stands in for PHP: reads the project and counts how often it starts.
    code = {
      views = 0,
      signs = 0,
      line = 3,
      files = { 'app/Post.php', 'app/Base.php' },
      folders = { 'resources/views', 'Modules/Blog/views' },
    }
    local function list_views()
      code.views = code.views + 1
      nio.sleep(20)
      local found = {}
      for _, folder in ipairs(code.folders) do
        for name in vim.fs.dir(root .. '/' .. folder, { depth = math.huge }) do
          local key = name:match('^(.*)%.blade%.php$')
          if key then
            found[#found + 1] = { key = key:gsub('/', '.'), path = folder .. '/' .. name }
          end
        end
      end
      nio.sleep(code.slow or 0)
      return found
    end
    function code:run(php)
      if php:find('getAllViews', 1, true) then
        return { result = list_views(), paths = code.folders }
      end
      code.signs = code.signs + 1
      local hangs = code.hangs
      code.hangs = nil
      nio.sleep(hangs and 60000 or 20)
      local result = not code.broken and { { line = code.line } } or nil
      return { result = result, paths = code.files }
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
    app:bind('laravel.utils.log', {
      debug = function(_, message)
        code.logged = message
      end,
    })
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

  it('does not hand a waiting request a list that misses a later view', function()
    code.slow = 60
    local _, joined = run(views, function()
      nio.sleep(40)
      write('resources/views/late.blade.php')
      return views()
    end)
    assert.equals(2, #joined)
  end)

  it('answers every request when PHP reports folders that are not visible here', function()
    code.folders = { 'resources/views', '/only/in/the/container' }
    assert.equals(1, #run(views, views, views))
    assert.equals(2, code.views)
    assert.same({ 'welcome' }, run(views))
    assert.equals(3, code.views)
  end)

  it('sees the first view of an empty module folder', function()
    run(views)
    write('Modules/Blog/views/first.blade.php')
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

  it('replaces a run that hangs', function()
    code.hangs = true
    app('override'):handle(vim.api.nvim_get_current_buf())
    local now = vim.uv.now
    vim.uv.now = function()
      return now() + 11000
    end
    local ok, line = pcall(signs)
    vim.uv.now = now
    assert.is_true(ok, line)
    assert.equals(3, line)
  end)

  it('reports an error when PHP prints something other than the result', function()
    code.broken = true
    app('override'):handle(vim.api.nvim_get_current_buf())
    assert(
      vim.wait(2000, function()
        return code.logged ~= nil
      end, 5),
      'No error logged'
    )
    code.broken = nil
    assert.equals(3, signs())
  end)

  it('asks for override signs every time when the files are unknown', function()
    code.files = nil
    signs()
    signs()
    assert.equals(2, code.signs)
  end)
end)
