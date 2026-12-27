-- laravel.nvim starts PHP twice on every buffer switch: to list all views for the "view does not
-- exists" diagnostic, and to find the methods that get an override sign. Upstream commit 095f572
-- removed the cache for the views, and each new list also left another set of file watchers behind.
-- This keeps both results for up to a minute while the files and folders behind them are unchanged.
-- Written for revision a50d0e9. Where a later one differs, the plugin's own code runs as usual.
local M = {}

-- Runs the plugin's own code, then lists the paths that decide its result. They are relative,
-- because the project can have another path inside a container.
local with_paths = [[
  ob_start();
  %s;
  $result = json_decode(ob_get_clean());
  $paths = [];
  %s
  $base = base_path() . DIRECTORY_SEPARATOR;
  $relative = fn ($path) => str_starts_with($path, $base) ? substr($path, strlen($base)) : $path;
  $paths = $paths === null ? null : array_map($relative, array_values(array_unique($paths)));
  echo json_encode(['result' => $result, 'paths' => $paths]);
]]

-- A folder changes when an entry appears, disappears or is renamed.
local view_folders = [[
  $finder = app('view')->getFinder();
  $folders = array_merge($finder->getPaths(), ...array_values($finder->getHints()));
  foreach ($result as $view) {
    // The key of a class component has one dot for each subfolder.
    if (($name = strstr($view->key, '::')) && !str_contains($view->path, '.blade.')) {
      $folders[] = base_path(dirname($view->path, substr_count($name, '.') + 1));
    }
  }
  foreach (array_unique($folders) as $folder) {
    if (str_starts_with(realpath($folder) ?: $folder, base_path('vendor') . DIRECTORY_SEPARATOR)) {
      continue;
    }
    if (is_dir($folder)) {
      foreach (\Symfony\Component\Finder\Finder::create()->directories()->in($folder) as $child) {
        $paths[] = $child->getPathname();
      }
    }
    // The parent of a folder that does not exist yet changes when it is created.
    while (!is_dir($folder)) {
      if ($folder === dirname($folder)) {
        $paths = null; // No parent exists, for example on an unmapped Windows drive.
        break 2;
      }
      $folder = dirname($folder);
    }
    $paths[] = $folder;
  }
]]

local class_files = [[
  $name = ($r ?? null) instanceof ReflectionClass ? $r->getName() : null;
  $classes = $name ? array_merge(
    [$name => $name], class_parents($name), class_implements($name), class_uses_recursive($name)
  ) : [];
  $file = fn ($class) => (new ReflectionClass($class))->getFileName();
  $paths = array_filter(array_map($file, $classes)) ?: null;
]]

---@async
---@param paths string[]
---@param before? { sec: integer, nsec: integer } Fails for a path that changed after this time.
---@return table<string, string>? stamps
local function read_stamps(paths, before)
  local stamps = {}
  for _, path in ipairs(paths) do
    local _, stat = require('nio').uv.fs_stat(path)
    if not stat then
      return -- For example, a path that only exists inside a container.
    end
    local mtime, ctime = stat.mtime, stat.ctime
    for _, time in ipairs({ mtime, ctime }) do
      if
        before and (time.sec > before.sec or time.sec == before.sec and time.nsec >= before.nsec)
      then
        return
      end
    end
    stamps[path] = table.concat({ mtime.sec, mtime.nsec, ctime.sec, ctime.nsec, stat.size }, '.')
  end
  return stamps
end

---@param app laravel.core.app
function M.register(app)
  local kept = { views = {}, signs = {} }

  -- `bindIf` leaves both services alone once upstream registers its own.
  app:bind('dotfiles.code', 'laravel.services.code')
  app:bindIf('laravel.services.code', function(arguments)
    local service = app('dotfiles.code', arguments)
    local run = service.run
    if type(run) ~= 'function' then
      return service
    end

    ---@async
    function service:run(code, ...)
      local ok, template = pcall(require, 'laravel.php-templates.views')
      local results, paths
      if ok and code == template then
        results, paths = kept.views, view_folders
      elseif type(code) == 'string' and code:find('hasPrototype', 1, true) then
        results, paths = kept.signs, class_files
      else
        return run(self, code, ...)
      end

      local nio = require('nio')
      local cwd = vim.uv.cwd()
      local key = cwd .. '\n' .. code
      local entry = results[key]
      if entry and vim.uv.now() - entry.time < 60000 then
        if not entry.stamps then
          return run(self, code, ...)
        end
        local unchanged = vim.deep_equal(read_stamps(vim.tbl_keys(entry.stamps)), entry.stamps)
        nio.scheduler()
        if unchanged then
          return entry.value
        end
      end

      local started = vim.uv.clock_gettime('realtime')
      local response = run(self, with_paths:format(code, paths), ...)
      nio.scheduler()
      if type(response) ~= 'table' or type(response.result) ~= 'table' then
        -- The addition does not fit this code, so do without it for a while.
        results[key] = { time = vim.uv.now() }
        return run(self, code, ...)
      end
      local stamps = type(response.paths) == 'table'
        and cwd == vim.uv.cwd()
        and read_stamps(vim.tbl_map(vim.fs.abspath, response.paths), started)
      nio.scheduler()
      results[key] = stamps and { value = response.result, stamps = stamps, time = vim.uv.now() }
        or nil
      return response.result
    end
    return service
  end)

  -- The plugin builds a loader for every request, so its file watchers only pile up.
  app:bind('dotfiles.views_loader', 'laravel.loaders.views_loader')
  app:bindIf('laravel.loaders.views_loader', function()
    local ok, watcher = pcall(require, 'laravel.core.watcher')
    return app('dotfiles.views_loader', {
      ['laravel.core.watcher'] = ok
        and setmetatable({ register = function() end }, { __index = watcher }),
    })
  end)

  -- Configuration, service providers and packages also decide which views exist. The User event
  -- follows every Artisan or Composer command run through the plugin.
  local group = vim.api.nvim_create_augroup('dotfiles-laravel-reuse', { clear = true })
  for event, pattern in pairs({
    BufWritePre = '*.php',
    BufWritePost = '*.php', -- A formatter can hold a save while a request lists the old views.
    FocusGained = '*',
    TermLeave = '*',
    User = 'laravel.events.cache_flushed',
  }) do
    vim.api.nvim_create_autocmd(event, {
      group = group,
      pattern = pattern,
      callback = function()
        kept.views = {}
      end,
    })
  end
end

return M
