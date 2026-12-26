-- laravel.nvim starts PHP twice on every buffer switch: to list all views for the "view does not
-- exists" diagnostic, and to find the methods that get an override sign. Upstream commit 095f572
-- removed the cache for the views, and each new list also left another set of file watchers behind.
-- This keeps both results until a file or folder they came from changes.
-- Remove `register_views` once upstream shares its views loader, and `register_override_signs` once
-- upstream keeps the methods of an unchanged class.
local M = {}

---@class LaravelReuseResult
---@field value any
---@field err? laravel.error
---@field paths? string[] Files and folders that decide the value. Without them it is not kept.

---@async
---@param path string
---@param before? integer[] Seconds and nanoseconds. Ignores a path that changed after this time.
---@return string? stamp
local function stamp(path, before)
  local _, stat = require('nio').uv.fs_stat(path)
  if not stat then
    return
  end
  for _, time in ipairs({ stat.mtime, stat.ctime }) do
    if before and (time.sec > before[1] or time.sec == before[1] and time.nsec >= before[2]) then
      return
    end
  end
  return table.concat(
    { stat.mtime.sec, stat.mtime.nsec, stat.ctime.sec, stat.ctime.nsec, stat.size },
    '.'
  )
end

---Shares one run of `load` between simultaneous requests, and keeps its result while the paths
---behind it stay unchanged.
---@param load async fun(): LaravelReuseResult
---@param lifetime? integer Milliseconds
local function reuse(load, lifetime)
  local nio = require('nio')
  local kept, running
  local started = 0

  local function start()
    started = started + 1
    local run = { id = started, done = nio.control.event() }
    running = run
    local cwd = vim.uv.cwd()
    local clock = assert(vim.uv.clock_gettime('realtime'))
    nio.run(function()
      local result = load()
      local stamps = result.paths and {}
      for _, path in ipairs(result.paths or {}) do
        stamps[path] = stamp(path, { clock.sec, clock.nsec })
        if not stamps[path] then
          -- Changed while PHP ran, or not visible from here, for example inside a container.
          stamps = nil
          break
        end
      end
      nio.scheduler()
      return { result = result, stamps = stamps, cwd = cwd, time = vim.uv.now() }
    end, function(ok, entry)
      run.ok, run.entry = ok, entry
      if running == run then
        running = nil
        kept = ok and entry.stamps and entry or nil
      end
      run.done.set()
    end)
    return run
  end

  ---@async
  local function is_current(entry)
    if entry.cwd ~= vim.uv.cwd() or lifetime and vim.uv.now() - entry.time > lifetime then
      return false
    end
    for path, value in pairs(entry.stamps) do
      if stamp(path) ~= value then
        return false
      end
    end
    return true
  end

  return {
    ---@async
    get = function()
      local requested = started
      while true do
        local run = running
        if not run then
          local entry = kept
          if entry and is_current(entry) then
            nio.scheduler()
            return entry.result.value
          end
          run = running or start()
        end
        run.done.wait()
        if not run.ok then
          error(run.entry, 0)
        end
        -- A run that began before this request may have missed a change, so check its paths first.
        if run.id > requested or not run.entry.stamps then
          return run.entry.result.value, run.entry.result.err
        end
      end
    end,
    forget = function()
      kept, running = nil, nil
    end,
  }
end

---A folder's stamp changes when an entry appears, disappears or is renamed.
---@async
---@param folder string
---@param paths table<string, true>
local function add_folders(folder, paths)
  local _, entries = require('nio').uv.fs_scandir(folder)
  if not entries then
    return
  end
  paths[folder] = true
  while true do
    local name, kind = vim.uv.fs_scandir_next(entries)
    if not name then
      return
    end
    -- Some file systems do not report the kind.
    if kind == 'directory' or kind == 'unknown' or not kind then
      add_folders(folder .. '/' .. name, paths)
    end
  end
end

local function register_views(app)
  local name = 'laravel.loaders.views_loader'
  app:bind('dotfiles.views_loader', name)

  local views = reuse(function()
    -- The stamps replace the plugin's watchers, which also miss new subfolders.
    local loader = app('dotfiles.views_loader', {
      ['laravel.core.watcher'] = { register = function() end },
    })
    local items, err = loader:load()
    local folder = not err and app('laravel.services.path'):get('views')
    if not folder then
      return { value = items, err = err }
    end
    local paths = {}
    add_folders(folder, paths)
    require('nio').scheduler()
    -- Views can also come from other places, such as modules.
    for _, view in ipairs(items) do
      if not view.isVendor then
        paths[vim.fs.dirname(vim.fs.abspath(view.path))] = true
      end
    end
    return { value = items, paths = vim.tbl_keys(paths) }
  end, 60000)

  app:singleton(name, function()
    return {
      load = function()
        return views.get()
      end,
    }
  end)
  return views.forget
end

-- Runs the plugin's own code, then lists the files behind the class that it inspected.
local with_files = [[
  ob_start();
  %s;
  $result = json_decode(ob_get_clean());
  $files = null;
  if (($r ?? null) instanceof ReflectionClass) {
    $files = collect([$r->getName()])
      ->merge(class_parents($r->getName()))
      ->merge(class_implements($r->getName()))
      ->merge(class_uses_recursive($r->getName()))
      ->map(fn ($class) => (new ReflectionClass($class))->getFileName())
      ->filter()
      ->map(fn ($file) => LaraveNvim::relativePath($file))
      ->unique()
      ->values();
  }
  echo json_encode(['result' => $result, 'files' => $files]);
]]

local function register_override_signs(app)
  local results = {}

  local function run(_, code)
    local key = vim.uv.cwd() .. '\n' .. code
    results[key] = results[key]
      or reuse(function()
        local response, err = app('laravel.services.code'):run(with_files:format(code))
        if err then
          return { value = {}, err = err }
        end
        require('nio').scheduler()
        return {
          value = response.result,
          paths = response.files and vim.tbl_map(vim.fs.abspath, response.files),
        }
      end)
    return results[key].get()
  end

  app:bind('override', function()
    return app('laravel.extensions.override.lib', { ['laravel.services.code'] = { run = run } })
  end)
  return function()
    results = {}
  end
end

---@param app laravel.core.app
function M.register(app)
  local forget_views = register_views(app)
  local forget_signs = register_override_signs(app)

  local group = vim.api.nvim_create_augroup('dotfiles-laravel-reuse', { clear = true })
  -- Configuration, service providers and packages also decide which views exist.
  vim.api.nvim_create_autocmd('BufWritePre', {
    group = group,
    pattern = '*.php',
    callback = forget_views,
  })
  vim.api.nvim_create_autocmd({ 'FocusGained', 'TermLeave' }, {
    group = group,
    callback = forget_views,
  })
  -- `cache:flush`, and every Artisan or Composer command run through the plugin.
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'laravel.events.cache_flushed',
    callback = function()
      forget_views()
      forget_signs()
    end,
  })
end

return M
