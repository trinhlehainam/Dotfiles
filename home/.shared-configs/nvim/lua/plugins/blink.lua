return { -- Autocompletion
  {
    'saghen/blink.compat',
    -- use v2.* for blink.cmp v1.*
    version = '2.*',
    -- lazy.nvim will automatically load the plugin when it's required by blink.cmp
    lazy = true,
    -- make sure to set opts so that lazy.nvim calls blink.compat's setup
    opts = {},
  },
  {
    -- https://cmp.saghen.dev/
    'saghen/blink.cmp',
    lazy = false, -- Advertise completion capabilities before any LSP client starts.
    version = '1.*',
    dependencies = {
      -- Snippet Engine
      {
        'L3MON4D3/LuaSnip',
        version = '2.*',
        build = (function()
          -- Build Step is needed for regex support in snippets.
          -- This step is not supported in many windows environments.
          -- Remove the below condition to re-enable on windows.
          if vim.fn.has('win32') == 1 or vim.fn.executable('make') == 0 then
            return
          end
          return 'make install_jsregexp'
        end)(),
        opts = {},
      },
      'folke/lazydev.nvim',
    },
    --- @module 'blink.cmp'
    --- @type blink.cmp.Config
    opts = {
      keymap = {
        preset = 'default',
      },

      appearance = {
        -- 'mono' (default) for 'Nerd Font Mono' or 'normal' for 'Nerd Font'
        -- Adjusts spacing to ensure icons are aligned
        nerd_font_variant = 'mono',
      },

      completion = {
        -- By default, you may press `<c-space>` to show the documentation.
        -- Optionally, set `auto_show = true` to show the documentation after a delay.
        documentation = { auto_show = false, auto_show_delay_ms = 500 },
      },

      sources = {
        default = { 'lazydev', 'lsp', 'path', 'snippets' },
        per_filetype = {
          php = { inherit_defaults = true, 'laravel' },
          blade = { inherit_defaults = true, 'laravel' },
          -- ProjX skips F# and VB projects, which Neovim detects as XML.
          xml = function()
            local filename = vim.api.nvim_buf_get_name(0):lower()
            if filename:match('%.fsproj$') or filename:match('%.vbproj$') then
              return { inherit_defaults = true, 'easy-dotnet' }
            end
            return { inherit_defaults = true }
          end,
        },
        providers = {
          lsp = {
            override = {
              get_completions = function(...)
                return require('utils.obsidian').complete_after_pause(...)
              end,
            },
          },
          -- https://github.com/folke/lazydev.nvim?tab=readme-ov-file#-installation
          lazydev = {
            name = 'LazyDev',
            module = 'lazydev.integrations.blink',
            score_offset = 100,
          },
          -- https://github.com/adalessa/laravel.nvim?tab=readme-ov-file#completion
          laravel = {
            name = 'laravel',
            module = 'blink.compat.source',
            score_offset = 95, -- show at a higher priority than lsp
          },
          ['easy-dotnet'] = {
            name = 'easy-dotnet',
            module = 'easy-dotnet.completion.blink',
            score_offset = 10000,
            async = true,
          },
        },
      },

      snippets = { preset = 'luasnip' },

      -- Blink.cmp includes an optional, recommended rust fuzzy matcher,
      -- which automatically downloads a prebuilt binary when enabled.
      --
      -- By default, we use the Lua implementation instead, but you may enable
      -- the rust implementation via `'prefer_rust_with_warning'`
      --
      -- See :h blink-cmp-config-fuzzy for more information
      fuzzy = { implementation = 'lua' },

      -- Shows a signature help window while you type arguments for a function
      signature = { enabled = true },
    },
  },
}
