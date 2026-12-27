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
        -- A project's own tests/vendor can have a handwritten autoload.php.
        -- Only skip it when Composer's generated loader is present too.
        filter_dir = function(name, rel_path, root)
          if name ~= 'vendor' then
            return true
          end
          local dir = vim.fs.joinpath(root, rel_path)
          return vim.fn.filereadable(vim.fs.joinpath(dir, 'autoload.php')) == 0
            or vim.fn.filereadable(vim.fs.joinpath(dir, 'composer', 'autoload_real.php')) == 0
        end,
      },
    })
  end,
}
