return {
  'nvim-neotest/neotest',
  cmd = 'Neotest',
  dependencies = {
    'nvim-neotest/nvim-nio',
    'nvim-lua/plenary.nvim',
    'antoinemadec/FixCursorHold.nvim',
    'nvim-treesitter/nvim-treesitter',

    -- adapters
    -- INFO: https://github.com/nvim-neotest/neotest?tab=readme-ov-file#supported-runners
    'nvim-neotest/neotest-plenary',
    'nvim-neotest/neotest-python',
    'olimorris/neotest-phpunit',
    'V13Axel/neotest-pest',
    'mrcjkb/rustaceanvim',
    'fredrikaverpil/neotest-golang',
  },
  config = function()
    local adapters = { require('neotest-plenary') }
    vim.list_extend(adapters, require('configs.lsp').get_neotest_adapters())
    require('neotest').setup({
      adapters = adapters,
      discovery = {
        -- Composer packages ship thousands of folders and their own tests. Check for its autoloader so
        -- a project's own `vendor` folder, such as tests/vendor, is still scanned.
        filter_dir = function(name, rel_path, root)
          return name ~= 'vendor'
            or not vim.uv.fs_stat(vim.fs.joinpath(root, rel_path, 'autoload.php'))
        end,
      },
    })
  end,
}
