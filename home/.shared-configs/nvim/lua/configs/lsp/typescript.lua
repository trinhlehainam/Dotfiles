local configuration = {
  inlayHints = {
    parameterNames = { enabled = 'literals' },
    parameterTypes = { enabled = true },
    variableTypes = { enabled = true },
    propertyDeclarationTypes = { enabled = true },
    functionLikeReturnTypes = { enabled = true },
    enumMemberValues = { enabled = true },
  },
  -- Conform owns formatting so it also works outside Biome projects.
  format = { enable = false },
}

---@type dotfiles.lsp.Language
return {
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue' },
  server_tools = {
    vtsls = { 'vtsls', 'vue-language-server' },
    vue_ls = { 'vtsls', 'vue-language-server' },
  },
  parsers = { 'javascript', 'tsx', 'typescript', 'html', 'css', 'vue' },
  tools = { 'vue-language-server', 'vtsls', 'prettierd', 'eslint_d', 'markuplint' },
  servers = {
    vue_ls = {},
    vtsls = {
      filetypes = { 'typescript', 'javascript', 'javascriptreact', 'typescriptreact', 'vue' },
      on_attach = function(client, bufnr)
        vim.api.nvim_buf_create_user_command(bufnr, 'TypeScriptVersion', function()
          client:exec_cmd({
            command = 'typescript.selectTypeScriptVersion',
            title = 'Select TypeScript version',
          }, { bufnr = bufnr })
        end, { desc = 'Choose bundled or workspace TypeScript for this client' })
      end,
      settings = {
        vtsls = {
          -- The first configuration is sent before on_init. A local SDK runs project code.
          autoUseWorkspaceTsdk = false,
          tsserver = {
            globalPlugins = {
              {
                name = '@vue/typescript-plugin',
                location = vim.fs.joinpath(
                  vim.fn.stdpath('data'),
                  'mason/packages/vue-language-server/node_modules/@vue/language-server'
                ),
                languages = { 'vue' },
                configNamespace = 'typescript',
                -- Keep Vue support when the user selects a workspace SDK.
                enableForWorkspaceTypeScriptVersions = true,
              },
            },
          },
        },
        -- Inlay hints config
        -- INFO: https://github.com/yioneko/nvim-vtsls?tab=readme-ov-file#other-useful-snippets
        typescript = configuration,
        javascript = configuration,
      },
    },
  },
  formatters = {
    javascript = { 'prettierd' },
    typescript = { 'prettierd' },
    javascriptreact = { 'rustywind', 'prettierd' },
    typescriptreact = { 'rustywind', 'prettierd' },
    vue = { 'rustywind', 'prettierd' },
  },
  linters = {
    javascriptreact = { 'markuplint' },
    typescriptreact = { 'markuplint' },
    vue = { 'eslint_d', 'markuplint' },
  },
}
