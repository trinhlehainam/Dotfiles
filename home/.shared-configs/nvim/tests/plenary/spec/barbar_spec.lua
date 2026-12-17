local child = require('child_nvim')

describe('barbar activation', function()
  it('loads on the first buffer key and displays the modified indicator', function()
    local root = vim.g.project_settings_test_repo_root
    local barbar_dir = vim.fn.stdpath('data') .. '/lazy/barbar.nvim'
    child.run({
      init = ('local root, barbar_dir = %q, %q\n'):format(root, barbar_dir)
        .. [=[
local spec = dofile(root .. '/lua/plugins/barbar.lua')[1]
spec.dir = barbar_dir
spec.dependencies = nil
require('lazy').setup({ spec }, dofile(vim.env.NVIM_TEST_RUNNER).lazy_options())

function _G.nvim_test_check()
  local plugin = require('lazy.core.config').plugins['barbar.nvim']
  assert(not plugin._.loaded, 'barbar must stay lazy before its first key')
  vim.fn.writefile({ 'first' }, 'first.txt')
  vim.fn.writefile({ 'second' }, 'second.txt')
  vim.cmd.edit('first.txt')
  vim.cmd.edit('second.txt')
  vim.api.nvim_feedkeys('b1', 'mx', false)
  assert(vim.fn.expand('%:t') == 'first.txt', 'the first key must switch buffers')
  assert(not vim.o.tabline:find('●', 1, true), 'a clean buffer must not show the modified indicator')
  local edited = vim.fn.exists('##BufModifiedSet') == 0 and vim.fn.bufnr('second.txt') or 0
  vim.api.nvim_buf_set_lines(edited, 0, 0, false, { 'edit' })
end

function _G.nvim_test_after_drain()
  assert(vim.o.tabline:find('●', 1, true), 'editing a buffer must show the modified indicator')
  local highlighted = vim.o.tabline:match('%%#BufferCurrent%a*#([%w_.-]+%.txt)')
  assert(highlighted == 'first.txt', 'the tabline must highlight the visible buffer, got ' .. tostring(highlighted))
end
]=],
    })
  end)
end)
