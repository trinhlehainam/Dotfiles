vim.filetype.add({
  extension = {
    conf = 'conf',
  },
})

---@type dotfiles.lsp.Language
return {
  filetypes = { 'sh', 'bash' },
  server_tools = { bashls = { 'bash-language-server', 'shellcheck' } },
  parsers = { 'bash' },
  tools = { 'bash-language-server', 'shellcheck' },
  servers = { bashls = {} },
  linters = { bash = { 'shellcheck' }, sh = { 'shellcheck' } },
  lint_on_save = false, -- bashls already runs ShellCheck automatically.
}
