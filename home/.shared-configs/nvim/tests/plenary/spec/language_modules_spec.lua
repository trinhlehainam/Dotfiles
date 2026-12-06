describe('shipped language modules', function()
  it('registers every module and keeps debug adapters with their package owner', function()
    require('configs.lsp')
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    vim.opt.runtimepath:prepend(vim.env.MASON_DIR or (plugins .. '/mason.nvim'))
    vim.opt.runtimepath:prepend(vim.env.MASON_DAP_DIR or (plugins .. '/mason-nvim-dap.nvim'))
    local packages = require('mason-nvim-dap.mappings.source').nvim_dap_to_package
    local root = vim.g.project_settings_test_repo_root .. '/lua/configs/lsp'
    for filename in vim.fs.dir(root) do
      local name = filename:match('^(.*)%.lua$')
      if name and name ~= 'init' and name ~= 'types' then
        local language = package.loaded['configs.lsp.' .. name]
        assert.is_table(language, 'Unregistered language module: ' .. filename)
        assert.is_nil(getmetatable(language), filename)
        local lines = vim.fn.readfile(root .. '/' .. filename)
        assert.is_true(
          vim.iter(lines):any(function(line)
            return vim.trim(line) == '---@type dotfiles.lsp.Language'
          end),
          'Missing language type annotation: ' .. filename
        )
        for _, adapter in ipairs(language.dap or {}) do
          assert.is_string(packages[adapter], 'Unknown Mason DAP adapter: ' .. adapter)
          assert.is_true(vim.tbl_contains(language.debug_tools or {}, packages[adapter]), filename)
          assert.is_false(vim.tbl_contains(language.tools or {}, packages[adapter]), filename)
        end
      end
    end
  end)
end)
