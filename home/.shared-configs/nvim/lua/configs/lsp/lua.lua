---@type dotfiles.lsp.Language
return {
  filetypes = { 'lua' },
  server_tools = { lua_ls = { 'lua-language-server' } },
  parsers = { 'lua' },
  tools = { 'lua-language-server', 'stylua' },
  servers = {
    lua_ls = {
      settings = {
        Lua = {
          completion = { callSnippet = 'Replace' },
          codeLens = { enable = true },
          -- lazydev adds the Neovim types only when an open file uses them, but
          -- lua_ls reports undefined globals in unopened files too.
          diagnostics = { globals = { 'vim' } },
        },
      },
    },
  },
  formatters = { lua = { 'stylua' } },
}
