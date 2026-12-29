local child = require('child_nvim')

describe('Cargo manifest activation', function()
  for _, first in ipairs({ 'new', 'existing' }) do
    it('attaches once per buffer when the first Cargo.toml is ' .. first, function()
      local root = vim.g.project_settings_test_repo_root
      local plugin = vim.env.CRATES_DIR or (vim.fn.stdpath('data') .. '/lazy/crates.nvim')
      assert.equals(1, vim.fn.isdirectory(plugin), 'crates.nvim missing; set CRATES_DIR')
      child.run({
        init = ('local root, plugin, first = %q, %q, %q\n'):format(
          root,
          vim.fs.abspath(plugin),
          first
        )
          .. [=[
local spec = dofile(root .. '/lua/plugins/crates.lua')
spec.dir = plugin
require('lazy').setup({ spec }, dofile(vim.env.NVIM_TEST_RUNNER).lazy_options())

function _G.nvim_test_check()
  local start, starts = vim.lsp.start, 0
  vim.lsp.start = function(config, ...)
    if config.name == 'crates.nvim' then
      starts = starts + 1
    end
    return start(config, ...)
  end
  vim.cmd.edit('notes.toml')
  assert(not package.loaded.crates)
  vim.fn.mkdir('existing')
  vim.fn.mkdir('new')
  vim.fn.writefile({ '[package]', 'name = "demo"', 'version = "0.1.0"' }, 'existing/Cargo.toml')
  for i, dir in ipairs({ first, first == 'new' and 'existing' or 'new' }) do
    vim.cmd.edit(dir .. '/Cargo.toml')
    assert(starts == i, ('%s manifest, expected %d starts, got %d'):format(dir, i, starts))
    assert(vim.fn.maparg('<leader>ca', 'n', false, true).buffer == 1)
  end
  vim.cmd.edit('notes.toml')
  assert(vim.fn.maparg('<leader>ca', 'n') == '')
end
]=],
      })
    end)
  end
end)
