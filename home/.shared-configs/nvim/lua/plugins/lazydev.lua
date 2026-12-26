return {
  -- `lazydev` configures Lua LSP for your Neovim config, runtime and plugins
  -- used for completion, annotations and signatures of Neovim apis
  'folke/lazydev.nvim',
  ft = 'lua',
  dependencies = {
    {
      -- https://github.com/DrKJeff16/wezterm-types?tab=readme-ov-file#installation
      'DrKJeff16/wezterm-types',
      lazy = true,
      version = false, -- Get the latest version
    },
  },
  opts = {
    -- lazydev loads `runtime` in every Lua workspace, which takes lua_ls seconds.
    -- It cannot be turned off, so give it a directory without Lua files and load the
    -- real runtime on demand.
    runtime = vim.env.VIMRUNTIME .. '/doc',
    library = {
      { path = vim.env.VIMRUNTIME, words = { require('features.lua_runtime').word } },
      -- Generated `lsp.<server>` and `Codesettings*` annotations; `vim.lsp.*` must not match.
      {
        path = 'codesettings.nvim/lua/codesettings/generated',
        words = { '%-%-%-.*%f[%w_.]lsp%.%l', '%-%-%-.*%f[%w_]Codesettings%u' },
      },
      -- Load luvit types when the `vim.uv` word is found
      { path = '${3rd}/luv/library', words = { 'vim%.uv' } },
      { path = 'wezterm-types', mods = { 'wezterm' } },
    },
  },
  config = function(_, opts)
    require('lazydev').setup(opts)
    require('features.lua_runtime').setup()
  end,
}
