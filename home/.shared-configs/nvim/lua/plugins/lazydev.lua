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
    -- Give it a directory without Lua files and load the real runtime on demand.
    runtime = vim.env.VIMRUNTIME .. '/doc',
    library = {
      { path = vim.env.VIMRUNTIME, words = { '%f[%w_]vim%.' } },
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
    -- lua_ls also checks unopened files. In a config or plugin they need the
    -- runtime even when the first file opened does not mention `vim`.
    vim.api.nvim_create_autocmd('LspAttach', {
      group = vim.api.nvim_create_augroup('dotfiles-lazydev-runtime', { clear = true }),
      callback = function(event)
        for _, workspace in ipairs(require('lazydev.workspace').for_buf(event.buf)) do
          if vim.fn.isdirectory(workspace.root .. '/lua') == 1 then
            workspace:add(vim.env.VIMRUNTIME)
          end
        end
      end,
    })
  end,
}
