describe('reusing Laravel views and override signs', function()
  local runtimepath, root, cwd, app, nio, php, registrations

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
    app('laravel.extensions.override.lib'):handle(buffer)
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

    package.loaded['laravel.core.app'] = nil
    app = require('laravel.core.app')
    app.container = require('laravel.core.container'):new()

    -- Stands in for PHP: reads the project and counts how often it starts.
    php = {
      views = 0,
      signs = 0,
      line = 3,
      files = { 'app/Post.php', 'app/Base.php' },
      folders = { 'resources/views', 'Modules/Blog/views' },
    }
    local function list_views()
      php.views = php.views + 1
      local found = {}
      for _, folder in ipairs(php.folders) do
        for name in vim.fs.dir(root .. '/' .. folder, { depth = math.huge }) do
          local key = name:match('^(.*)%.blade%.php$')
          if key then
            found[#found + 1] = { key = key:gsub('/', '.'), path = folder .. '/' .. name }
          end
        end
      end
      nio.sleep(php.slow or 0)
      local paths = vim.deepcopy(php.folders)
      for _, folder in ipairs(php.folders) do
        for name, kind in vim.fs.dir(root .. '/' .. folder, { depth = math.huge }) do
          if kind == 'directory' then
            paths[#paths + 1] = folder .. '/' .. name
          end
        end
      end
      return found, paths
    end
    app:bind('laravel.services.api', {
      run = function(_, _, args)
        local code = table.concat(vim.fn.readfile(args[1]), '\n')
        nio.sleep(20)
        nio.scheduler()
        local result, paths
        if code:find('getAllViews', 1, true) then
          result, paths = list_views()
        else
          php.signs = php.signs + 1
          result, paths = { { line = php.line } }, php.files
        end
        if code:find('ob_get_clean', 1, true) then
          result = { result = php.wrong_result or result, paths = paths }
        end
        local failed = php.rejects and code:find(php.rejects, 1, true)
        return {
          failed = function()
            return failed
          end,
          prettyErrors = function()
            return 'failed'
          end,
          raw = function()
            local output = vim.json.encode(result)
            return {
              '__NEOVIM_LARAVEL_START_OUTPUT__' .. output .. '__NEOVIM_LARAVEL_END_OUTPUT__',
            }
          end,
        }
      end,
    })
    app:bind('laravel.services.code.pre_script', function()
      return ''
    end)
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
    assert.same({ 'welcome' }, run(views))
    assert.same({ 'welcome' }, run(views))
    assert.equals(1, php.views)
    assert.equals(registrations, #require('laravel.core.watcher').info().registrations)
  end)

  it('sees views created and deleted by other programs', function()
    run(views)
    write('resources/views/new/deep/page.blade.php')
    write('Modules/Blog/views/first.blade.php')
    local found = run(views)
    table.sort(found)
    assert.same({ 'first', 'new.deep.page', 'welcome' }, found)

    vim.fn.delete(root .. '/resources/views/new/deep/page.blade.php')
    assert.equals(2, #run(views))
    assert.equals(3, php.views)
  end)

  it('gives every request a list that is no older than the request', function()
    php.slow = 60
    local _, later = run(views, function()
      -- Timers count from the loop's cached time, so refresh it or this can end too early.
      vim.uv.update_time()
      nio.sleep(50)
      write('resources/views/late.blade.php')
      return views()
    end)
    assert.equals(2, #later)
    assert.equals(2, #run(views))
  end)

  it('lists the views every time when a folder is not visible here', function()
    php.folders = { 'resources/views', '/only/in/the/container' }
    run(views)
    run(views)
    assert.equals(2, php.views)
  end)

  it('lists the views again after a save, a focus change or a cache flush', function()
    for _, event in ipairs({
      { 'BufWritePre', { pattern = 'config/view.php' } },
      { 'BufWritePost', { pattern = 'config/view.php' } },
      { 'FocusGained', {} },
      { 'User', { pattern = 'laravel.events.cache_flushed' } },
    }) do
      run(views)
      local before = php.views
      vim.api.nvim_exec_autocmds(event[1], event[2])
      run(views)
      assert.equals(before + 1, php.views, event[1])
    end
  end)

  it('keeps override signs until a file behind the class changes', function()
    assert.equals(3, signs())
    assert.equals(3, signs())
    assert.equals(1, php.signs)

    php.line = 5
    write('app/Base.php', 'changed')
    assert.equals(5, signs())
    assert.equals(2, php.signs)
  end)

  it('lists the views again when a request ends while a save is waiting for a formatter', function()
    vim.api.nvim_exec_autocmds('BufWritePre', { pattern = 'config/view.php' })
    run(views)
    vim.api.nvim_exec_autocmds('BufWritePost', { pattern = 'config/view.php' })
    run(views)
    assert.equals(2, php.views)
  end)

  -- The added PHP, with stand-ins for the parts of Laravel that it uses.
  local laravel = [=[
namespace Symfony\Component\Finder {
  class Finder {
    static function create() { return new self; }
    function directories() { return $this; }
    function in($folder) {
      $all = new \RecursiveIteratorIterator(
        new \RecursiveDirectoryIterator($folder, \FilesystemIterator::SKIP_DOTS),
        \RecursiveIteratorIterator::SELF_FIRST
      );
      return new \CallbackFilterIterator($all, fn ($entry) => $entry->isDir());
    }
  }
}
namespace {
  function base_path($path = '') {
    return getcwd() . ($path === '' ? '' : DIRECTORY_SEPARATOR . $path);
  }
  function app() {
    return new class {
      function getFinder() { return $this; }
      function getPaths() { return [base_path('resources/views')]; }
      function getHints() {
        return [
          'late' => [base_path('Modules/Late/views')],
          'local' => [base_path('vendor-local/views')],
          'package' => [base_path('vendor/acme/views')],
          ...HINTS,
        ];
      }
    };
  }
  %s
}]=]

  -- Returns what the added PHP reports, given more PHP array items for the registered folders.
  local function run_added_php(hints)
    write('resources/views/area/page.blade.php')
    write('vendor-local/views/a.blade.php')
    write('vendor/acme/views/a.blade.php')
    write('app/View/Components/Forms/Input.php')
    write('app/View/Components/Card/Panel.php')
    app:bind('dotfiles.code', function()
      return {
        run = function(_, code)
          local script = laravel:gsub('%%s', function()
            return code
          end)
          local result = vim
            .system({ 'php', '-n' }, {
              cwd = root,
              stdin = '<?php\n' .. script:gsub('HINTS', '[' .. hints .. ']'),
              text = true,
              timeout = 10000,
            })
            :wait()
          assert.equals(0, result.code, 'PHP failed or did not stop')
          assert.equals('', result.stderr .. (result.stdout:match('^%s*[^%s{].*') or ''))
          php.output = vim.json.decode(result.stdout)
          return php.output
        end,
      }
    end)
    local name = 'laravel.php-templates.views'
    local original = require(name)
    package.loaded[name] = [[
      echo json_encode([
        ['key' => 'welcome', 'path' => 'resources/views/welcome.blade.php'],
        ['key' => 'ui::forms.input', 'path' => 'app/View/Components/Forms/Input.php'],
      ])]]
    local ok, err = pcall(run, function()
      return app('laravel.services.code'):run(package.loaded[name])
    end)
    package.loaded[name] = original
    assert(ok, err)
    return php.output
  end

  it('tracks every folder that can change the list of views', function()
    if vim.fn.executable('php') == 0 then
      return pending('needs PHP')
    end
    local paths = vim.tbl_map(vim.fs.normalize, run_added_php('').paths)
    table.sort(paths)
    assert.same({
      'Modules',
      'app/View/Components',
      'app/View/Components/Card',
      'app/View/Components/Forms',
      'resources/views',
      'resources/views/area',
      'vendor-local/views',
    }, paths)
  end)

  it('does not keep the views when a registered folder has no existing parent', function()
    if vim.fn.executable('php') == 0 then
      return pending('needs PHP')
    end
    -- `dirname()` returns an empty path unchanged, like the root of an unmapped Windows drive.
    local output = run_added_php("'lost' => ['']")
    assert.equals('welcome', output.result[1].key)
    assert.equals(vim.NIL, output.paths)
  end)

  describe('with a different plugin revision', function()
    local restore

    local function replace(name, value)
      local original = package.loaded[name]
      package.loaded[name] = value
      restore[#restore + 1] = function()
        package.loaded[name] = original
      end
    end

    local function assert_works()
      assert.same({ 'welcome' }, run(views))
      assert.same({ 'welcome' }, run(views))
      assert.equals(3, signs())
      assert.equals(3, signs())
    end

    before_each(function()
      restore = {}
    end)

    after_each(function()
      for _, undo in ipairs(restore) do
        undo()
      end
    end)

    it('works without reuse when PHP rejects the addition', function()
      php.rejects = 'ob_get_clean'
      assert_works()
      -- One failed attempt each, then only the plugin's own code.
      assert.equals(3, php.views)
      assert.equals(3, php.signs)
    end)

    it('works when the result has another format', function()
      php.wrong_result = 'text'
      assert_works()
    end)

    it('works when the inspected class is in another variable', function()
      php.files = nil
      assert_works()
      assert.equals(2, php.signs)
    end)

    it('works when the view template is renamed', function()
      local views_template = require('laravel.php-templates.views')
      require('laravel.loaders.views_loader')
      replace('laravel.php-templates.renamed', views_template)
      replace('laravel.php-templates.views', nil)
      package.preload['laravel.php-templates.views'] = function()
        error('gone')
      end
      restore[#restore + 1] = function()
        package.preload['laravel.php-templates.views'] = nil
      end
      app:bind('laravel.loaders.views_loader', function()
        return {
          load = function()
            return app('laravel.services.code'):fromTemplate('renamed')
          end,
        }
      end)
      assert_works()
      assert.equals(2, php.views)
    end)

    it('works when the PHP service is renamed', function()
      local Class = require('laravel.utils.class')
      local service = require('laravel.services.code')
      replace('laravel.services.renamed', service)
      replace('laravel.services.code', nil)
      package.preload['laravel.services.code'] = function()
        error('gone')
      end
      restore[#restore + 1] = function()
        package.preload['laravel.services.code'] = nil
      end
      local loader = Class({ code = 'laravel.services.renamed' })
      function loader:load()
        return self.code:fromTemplate('views')
      end
      replace('laravel.loaders.views_loader', loader)
      local inject = require('laravel.extensions.override.lib')._inject
      inject.code = 'laravel.services.renamed'
      restore[#restore + 1] = function()
        inject.code = 'laravel.services.code'
      end
      assert_works()
      assert.equals(2, php.views)
    end)

    it('works when the constructor or the watcher changes', function()
      local used
      replace('laravel.core.watcher', {
        watch = function()
          used = true
        end,
      })
      replace('laravel.loaders.views_loader', {
        new = function()
          return {
            load = function()
              require('laravel.core.watcher').watch()
              return app('laravel.services.code'):fromTemplate('views')
            end,
          }
        end,
      })
      assert_works()
      assert.is_true(used)
    end)

    it('leaves services alone that the plugin registers itself', function()
      app.container = require('laravel.core.container'):new()
      local own = {}
      app:bind('laravel.services.code', own)
      app:bind('laravel.loaders.views_loader', own)
      require('features.laravel_reuse').register(app)
      assert.equals(own, app('laravel.services.code'))
      assert.equals(own, app('laravel.loaders.views_loader'))
    end)
  end)
end)
