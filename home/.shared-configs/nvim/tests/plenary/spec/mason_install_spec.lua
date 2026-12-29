describe('on-demand Mason installation', function()
  local original, registry, state, installer, warnings

  local function drain()
    vim.wait(20, function()
      return false
    end, 1)
  end

  before_each(function()
    original = {
      registry = package.loaded['mason-registry'],
      location = package.loaded['mason-core.installer.InstallLocation'],
      installer = package.loaded['utils.mason_install'],
      notify = vim.notify,
    }
    registry, state = require('fake_mason').new()
    package.loaded['mason-registry'] = registry
    package.loaded['mason-core.installer.InstallLocation'] = state.location
    package.loaded['utils.mason_install'] = nil
    warnings = {}
    vim.notify = function(message)
      warnings[#warnings + 1] = message
    end
    installer = require('utils.mason_install')
  end)

  after_each(function()
    drain()
    package.loaded['mason-registry'] = original.registry
    package.loaded['mason-core.installer.InstallLocation'] = original.location
    state.cleanup()
    package.loaded['utils.mason_install'] = original.installer
    vim.notify = original.notify
  end)

  it('uses installed packages without refreshing the registry', function()
    state.seed('pyright')
    local done
    installer.ensure({ 'pyright' }, function(ok)
      done = ok
    end)
    drain()
    assert.is_true(done)
    assert.same({}, state.refreshes)
    assert.same({}, state.installs)
  end)

  it('coalesces refreshes and shared packages, and waits for every dependency', function()
    local first, second
    installer.ensure({ 'vtsls', 'vue' }, function(ok)
      first = ok
    end)
    installer.ensure({ 'vue' }, function(ok)
      second = ok
    end)
    drain()
    assert.equals(1, #state.refreshes)
    state.refresh()
    drain()
    table.sort(state.installs)
    assert.same({ 'vtsls', 'vue' }, state.installs)
    state.finish('vue', true)
    drain()
    assert.is_nil(first)
    assert.is_true(second)
    state.finish('vtsls', true)
    drain()
    assert.is_true(first)
  end)

  it('joins an installation started by the Mason UI', function()
    state.installing.pyright = true
    local done
    installer.ensure({ 'pyright' }, function(ok)
      done = ok
    end)
    drain()
    state.refresh()
    drain()
    assert.same({}, state.installs)
    assert.is_nil(done)
    state.finish('pyright', true)
    drain()
    assert.is_true(done)
  end)

  it('accepts packages installed while registry refresh was pending', function()
    local done
    installer.ensure({ 'ruff' }, function(ok)
      done = ok
    end)
    drain()
    state.seed('ruff')
    state.refresh()
    drain()
    assert.is_true(done)
    assert.same({}, state.installs)
  end)

  it('warns once on failure, avoids retries, and recovers after manual installation', function()
    local results = {}
    local function finished(ok)
      results[#results + 1] = ok
    end
    installer.ensure({ 'ruff' }, finished)
    drain()
    state.refresh()
    drain()
    state.finish('ruff', false)
    drain()
    installer.ensure({ 'ruff' }, finished)
    drain()
    assert.same({ false, false }, results)
    assert.equals(1, #warnings)
    assert.matches(':MasonInstall ruff', warnings[1], 1, true)
    assert.equals(1, #state.installs)
    state.finish('ruff', true)
    drain()
    installer.ensure({ 'ruff' }, finished)
    drain()
    assert.same({ false, false, true }, results)
  end)

  for _, name in ipairs({ 'unknown', 'throws' }) do
    it('reports ' .. name .. ' without crashing or blocking other packages', function()
      local done
      installer.ensure({ name, 'ruff' }, function(ok)
        done = ok
      end)
      drain()
      state.refresh(false)
      drain()
      state.finish('ruff', true)
      drain()
      assert.is_false(done)
      assert.equals(1, #warnings)
    end)
  end

  it('collects requests arriving during an asynchronous refresh', function()
    installer.ensure({ 'pyright' }, function() end)
    drain()
    installer.ensure({ 'ruff' }, function() end)
    drain()
    assert.equals(1, #state.refreshes)
    state.refresh()
    drain()
    table.sort(state.installs)
    assert.same({ 'pyright', 'ruff' }, state.installs)
    state.finish('pyright', true)
    state.finish('ruff', true)
  end)

  it('completes an empty dependency list asynchronously', function()
    local done
    installer.ensure({}, function(ok)
      done = ok
    end)
    assert.is_nil(done)
    drain()
    assert.is_true(done)
  end)

  for _, phase in ipairs({ 'before request', 'during refresh' }) do
    it('waits for links and receipt when a package directory appears ' .. phase, function()
      local done
      state.installing.pyright = true
      if phase == 'before request' then
        state.promote('pyright')
      end
      installer.ensure({ 'pyright' }, function(ok)
        done = ok
      end)
      drain()
      state.promote('pyright')
      state.refresh()
      drain()
      assert.is_nil(done)
      assert.same({}, state.installs)
      state.finish('pyright', true)
      drain()
      assert.is_true(done)
    end)
  end

  it('uses the cached registry and releases the queue if refresh throws', function()
    registry.refresh = function()
      error('corrupt registry timestamp')
    end
    local done
    installer.ensure({ 'pyright' }, function(ok)
      done = ok
    end)
    drain()
    assert.same({ 'pyright' }, state.installs)
    state.finish('pyright', true)
    drain()
    assert.is_true(done)
    installer.ensure({ 'ruff' }, function() end)
    drain()
    assert.same({ 'pyright', 'ruff' }, state.installs)
  end)
end)

describe('Mason package promotion on Windows', function()
  local Context, fs, async, platform, original
  local root, staging, destination, context

  before_each(function()
    local plugin = vim.env.MASON_DIR or (vim.fn.stdpath('data') .. '/lazy/mason.nvim')
    original = { rtp = vim.o.runtimepath }
    vim.opt.runtimepath:append(vim.fs.abspath(plugin))
    Context = require('mason-core.installer.context')
    fs = require('mason-core.fs')
    async = require('mason-core.async')
    platform = require('mason-core.platform')
    original.promote, original.unix = Context.promote_cwd, rawget(platform.is, 'unix')
    original.sync, original.retry, original.sleep = fs.sync.rename, fs.async.rename, async.sleep

    root = vim.fn.tempname()
    local location = require('mason-core.installer.InstallLocation'):new(root)
    staging, destination = location:staging('tool'), location:package('tool')
    vim.fn.mkdir(staging, 'p')
    vim.fn.mkdir(location:package(), 'p')
    vim.fn.writefile({ 'binary' }, staging .. '/tool.exe')
    local pkg = {
      is_installed = function()
        return false
      end,
      get_install_path = function()
        return destination
      end,
    }
    context = Context:new({ package = pkg, location = location }, {}, {})
    context.cwd:set(staging)
    -- Run the pinned Mason code on all platforms. Windows skips mkdir before
    -- the move. Its failed synchronous rename returns without raising.
    platform.is.unix = false
    fs.sync.rename = function() end
    require('utils.mason_windows')
  end)

  after_each(function()
    Context.promote_cwd, platform.is.unix = original.promote, original.unix
    fs.sync.rename, fs.async.rename, async.sleep = original.sync, original.retry, original.sleep
    package.loaded['utils.mason_windows'] = nil
    vim.o.runtimepath = original.rtp
    vim.fn.delete(root, 'rf')
  end)

  local function promote()
    async.run_blocking(function()
      context:promote_cwd()
    end)
  end

  it('leaves a successful first move alone', function()
    fs.sync.rename = original.sync
    async.sleep = function()
      error('Unexpected retry')
    end
    promote()
    assert.equals(destination, context.cwd:get())
    assert.same({ 'binary' }, vim.fn.readfile(destination .. '/tool.exe'))
  end)

  it('retries a locked directory before linking the real staged file', function()
    local attempts = 0
    fs.async.rename = function(from, to)
      attempts = attempts + 1
      if attempts == 1 then
        error('EPERM: file in use', 0)
      end
      original.retry(from, to)
    end
    promote()
    assert.equals(2, attempts)
    assert.equals(destination, context.cwd:get())
    assert.same({ 'binary' }, vim.fn.readfile(destination .. '/tool.exe'))
  end)

  it('bounds retries and leaves cleanup pointing at staging', function()
    local attempts = 0
    async.sleep = function() end
    fs.async.rename = function()
      attempts = attempts + 1
      error('EBUSY: still locked', 0)
    end
    local ok, err = pcall(promote)
    assert.is_false(ok)
    assert.matches('EBUSY', err)
    assert.is_true(attempts > 1 and attempts <= 5)
    assert.equals(staging, context.cwd:get())
  end)

  it('stops on a permanent filesystem error', function()
    local attempts = 0
    fs.async.rename = function()
      attempts = attempts + 1
      error('ENOSPC: disk full', 0)
    end
    local ok, err = pcall(promote)
    assert.is_false(ok)
    assert.matches('ENOSPC', err)
    assert.equals(1, attempts)
    assert.equals(staging, context.cwd:get())
  end)

  it('protects a destination that appears while waiting', function()
    async.sleep = function()
      vim.fn.mkdir(destination)
      vim.fn.writefile({ 'other' }, destination .. '/tool.exe')
    end
    assert.has_error(promote)
    assert.equals(staging, context.cwd:get())
    assert.same({ 'other' }, vim.fn.readfile(destination .. '/tool.exe'))
  end)
end)
