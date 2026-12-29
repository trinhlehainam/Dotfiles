---@type dotfiles.lsp.Language
return {
  filetypes = { 'html' },
  server_tools = { html = { 'html-lsp' } },
  parsers = { 'html' },
  tools = { 'html-lsp' },
  -- The server crashes on <style> blocks when its css settings are missing.
  servers = { html = { settings = { css = { validate = true } } } },
}
