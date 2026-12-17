-- https://github.com/MeanderingProgrammer/render-markdown.nvim
return {
  'MeanderingProgrammer/render-markdown.nvim',
  ft = 'markdown',
  dependencies = { 'nvim-treesitter/nvim-treesitter', 'nvim-tree/nvim-web-devicons' }, -- if you prefer nvim-web-devicons
  ---@module 'render-markdown'
  ---@type render.md.UserConfig
  opts = {
    preset = 'obsidian',
    -- https://github.com/MeanderingProgrammer/render-markdown.nvim?tab=readme-ov-file#completions
    completions = { lsp = { enabled = true } },
    win_options = {
      wrap = { default = vim.o.wrap, rendered = true },
      linebreak = { default = vim.o.linebreak, rendered = true },
    },
    code = {
      sign = false,
    },
  },
}
