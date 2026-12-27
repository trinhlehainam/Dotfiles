local child = dofile('tests/plenary/helpers/child_nvim.lua')
local stage = assert(vim.env.NVIM_TEST_STAGE, 'run make test-plugin-load')
local vault = stage .. '/vault'
vim.fn.mkdir(vault .. '/.obsidian', 'p')

-- Tree-sitter installs absolute query links. Keep every link inside the disposable copy.
local source = assert(vim.uv.fs_realpath(vim.env.NVIM_TEST_DATA_DIR))
local data = assert(vim.uv.fs_realpath(vim.fn.stdpath('data')))
for path, kind in vim.fs.dir(data, { depth = math.huge }) do
  if kind == 'link' then
    local link = vim.fs.joinpath(data, path)
    local target = assert(vim.uv.fs_realpath(link), 'Broken link: ' .. path)
    if not vim.fs.relpath(data, target) then
      local relative = assert(vim.fs.relpath(source, target), 'External link: ' .. path)
      local copy = vim.fs.joinpath(data, relative)
      assert(vim.uv.fs_unlink(link))
      assert(vim.uv.fs_symlink(copy, link, { dir = vim.fn.isdirectory(copy) == 1 }))
    end
  end
end

local init = ('local repo = %q\n'):format(vim.fn.getcwd())
  .. [=[
local lockfile = vim.env.NVIM_TEST_ROOT .. '/lazy-lock.json'
local options = dofile(vim.env.NVIM_TEST_RUNNER).lazy_options()
options.lockfile = lockfile
local load_events = {}
vim.api.nvim_create_autocmd('User', {
  pattern = 'LazyLoad',
  callback = function(event) load_events[event.data] = true end,
})
vim.api.nvim_create_autocmd('User', {
  pattern = 'LazyDone',
  once = true,
  callback = function() load_events['lazy.nvim'] = true end,
})
vim.opt.runtimepath:prepend(repo)
require('configs.bootstrap').setup({ lazy = { config = options } })

local plugins, pending
local failures = {}

local function verify_revision(plugin, job, lock)
  local name = plugin.name
  if plugin.virtual then
    io.stdout:write(name .. ' (virtual)\n')
    return
  end
  local git = job:wait(2000)
  if git.code ~= 0 then
    failures[#failures + 1] = ('%s checkout unavailable (exit %d): %s'):format(name, git.code, git.stderr or '')
    return
  end
  local revision = vim.trim(git.stdout)
  io.stdout:write(name .. ' ' .. revision .. '\n')
  if not lock[name] or lock[name].commit ~= revision then
    failures[#failures + 1] = name .. ' checkout does not match the staged lock'
  end
end

function _G.nvim_test_check()
  local lazy = require('lazy')
  plugins = lazy.plugins()
  assert(#plugins > 0 and load_events['lazy.nvim'], 'Lazy did not resolve the full configuration')
  table.sort(plugins, function(a, b) return a.name < b.name end)
  pending = vim.tbl_filter(function(plugin) return not plugin._.loaded end, plugins)

  local lock = vim.json.decode(table.concat(vim.fn.readfile(lockfile), '\n'))
  -- Serial Git launches alone can exceed the 30 s timeout on Windows.
  -- Limit concurrency and keep the output in plugin order.
  local batch_size = 4
  for first = 1, #plugins, batch_size do
    local last = math.min(first + batch_size - 1, #plugins)
    local jobs = {}
    for i = first, last do
      local plugin = plugins[i]
      if not plugin.virtual then
        jobs[i] = vim.system({ 'git', '-C', plugin.dir, 'rev-parse', '--verify', 'HEAD' }, { text = true })
      end
    end
    for i = first, last do
      verify_revision(plugins[i], jobs[i], lock)
    end
  end
  for _, name in ipairs(vim.fn.sort(vim.tbl_keys(require('lazy.core.config').spec.disabled))) do
    io.stdout:write('Skipped disabled plugin ' .. name .. '\n')
  end
  if #pending > 0 then
    lazy.load({ plugins = pending })
  end
end

function _G.nvim_test_after_drain(record_notification)
  -- Noice can retain notifications instead of emitting a Neovim message.
  local noice = package.loaded['noice.message.manager']
  if noice then
    for _, message in ipairs(noice.get({ event = 'notify' }, { history = true, sort = true })) do
      record_notification(message:content(), message.level)
    end
  end

  if not pending then
    return
  end
  local loaded = 0
  for _, plugin in ipairs(plugins) do
    if plugin._.loaded and load_events[plugin.name] then
      loaded = loaded + 1
    else
      failures[#failures + 1] = 'Missing load completion for ' .. plugin.name
    end
  end
  io.stdout:write(('Plugin load coverage %d/%d (%d initially lazy)\n'):format(loaded, #plugins, #pending))
  if not vim.g.did_very_lazy then
    io.stdout:write('Unexercised condition: natural VeryLazy activation\n')
  end
  io.stdout:write('Unexercised conditions: shutdown, interactive UI, VS Code, filetype and project-specific actions\n')
  assert(#failures == 0, table.concat(failures, '\n'))
end
]=]

if not child.run_staged(stage, { cwd = vault, drain_ms = 1000, init = init }) then
  vim.cmd.cquit({ count = 1 })
end
