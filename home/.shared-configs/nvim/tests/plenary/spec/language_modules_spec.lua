describe('shipped language modules', function()
  local runtimepath

  before_each(function()
    runtimepath = vim.o.runtimepath
  end)

  after_each(function()
    vim.o.runtimepath = runtimepath
  end)

  it('registers every module and keeps debug adapters with their package owner', function()
    local registry = require('configs.lsp')
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    for _, dir in ipairs({
      vim.env.MASON_DIR or (plugins .. '/mason.nvim'),
      vim.env.MASON_DAP_DIR or (plugins .. '/mason-nvim-dap.nvim'),
    }) do
      assert.equals(1, vim.fn.isdirectory(dir), 'Missing test plugin: ' .. dir)
      vim.opt.runtimepath:prepend(dir)
    end
    local packages = require('mason-nvim-dap.mappings.source').nvim_dap_to_package
    local root = vim.g.project_settings_test_repo_root .. '/lua/configs/lsp'
    for filename in vim.fs.dir(root) do
      local name = filename:match('^(.*)%.lua$')
      if name and name ~= 'init' and name ~= 'types' then
        assert.is_true(vim.tbl_contains(registry.module_names, name), 'Unregistered: ' .. filename)
        local language = require('configs.lsp.' .. name)
        assert.is_nil(getmetatable(language), filename)
        for _, filetype in ipairs(language.filetypes or {}) do
          assert.is_true(vim.tbl_contains(registry.by_filetype[filetype] or {}, language), filetype)
        end
        for _, adapter in ipairs(language.dap or {}) do
          assert.is_string(packages[adapter], 'Unknown Mason DAP adapter: ' .. adapter)
          assert.is_true(vim.tbl_contains(language.debug_tools or {}, packages[adapter]), filename)
          assert.is_false(vim.tbl_contains(language.tools or {}, packages[adapter]), filename)
        end
      end
    end
  end)
end)
