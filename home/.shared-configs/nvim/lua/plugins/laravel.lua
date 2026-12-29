-- https://adalessa.github.io/laravel-nvim-docs/docs/getting-started/
-- Keep built-in keys outside PHP and Blade. The other pickers also work from
-- composer.json and frontend files. Quicker owns <leader>lo in every filetype.
local filetypes = { 'php', 'blade' }

return {
  'adalessa/laravel.nvim',
  commit = 'a50d0e9e846841a8c24dc517a66286031ec5ac90', -- See the view loader contract in tests/README.md.
  dependencies = {
    'MunifTanjim/nui.nvim',
    'nvim-lua/plenary.nvim',
    'nvim-neotest/nvim-nio',
  },
  ft = filetypes,
  event = {
    'BufEnter composer.json',
  },
  cmd = { 'Laravel' },
  keys = {
    {
      '<leader>ll',
      function()
        Laravel.pickers.laravel()
      end,
      desc = 'Laravel: Open Laravel Picker',
    },
    {
      '<c-g>',
      function()
        Laravel.commands.run('view:finder')
      end,
      ft = filetypes,
      desc = 'Laravel: Open View Finder',
    },
    {
      '<leader>la',
      function()
        Laravel.pickers.artisan()
      end,
      desc = 'Laravel: Open Artisan Picker',
    },
    {
      '<leader>lt',
      function()
        Laravel.commands.run('actions')
      end,
      desc = 'Laravel: Open Actions Picker',
    },
    {
      '<leader>lr',
      function()
        Laravel.pickers.routes()
      end,
      desc = 'Laravel: Open Routes Picker',
    },
    {
      '<leader>lh',
      function()
        Laravel.run('artisan docs')
      end,
      desc = 'Laravel: Open Documentation',
    },
    {
      '<leader>lm',
      function()
        Laravel.pickers.make()
      end,
      desc = 'Laravel: Open Make Picker',
    },
    {
      '<leader>lc',
      function()
        Laravel.pickers.commands()
      end,
      desc = 'Laravel: Open Commands Picker',
    },
    {
      '<leader>lO',
      function()
        Laravel.pickers.resources()
      end,
      ft = filetypes,
      desc = 'Laravel: Open Resources Picker',
    },
    {
      '<leader>lp',
      function()
        Laravel.commands.run('command_center')
      end,
      desc = 'Laravel: Open Command Center',
    },
    {
      '<leader>lu',
      function()
        Laravel.commands.run('hub')
      end,
      desc = 'Laravel Artisan hub',
    },
    {
      'gf',
      function()
        local ok, res = pcall(function()
          if Laravel.app('gf').cursorOnResource() then
            return "<cmd>lua Laravel.commands.run('gf')<cr>"
          end
        end)
        if not ok or not res then
          return 'gf'
        end
        return res
      end,
      ft = filetypes,
      expr = true,
      noremap = true,
    },
  },
  opts = {
    features = {
      pickers = {
        provider = 'snacks', -- "snacks | telescope | fzf-lua | ui-select"
      },
    },
    user_providers = {
      {
        name = 'dotfiles.views',
        register = function(app)
          -- This revision makes a fresh loader on each request. A retained watcher
          -- would rerun PHP for every old request whenever a Blade file changes.
          app:bind('dotfiles.views_loader', 'laravel.loaders.views_loader')
          app:bindIf('laravel.loaders.views_loader', function()
            return app('dotfiles.views_loader', {
              ['laravel.core.watcher'] = { register = function() end },
            })
          end)
        end,
      },
    },
  },
}
