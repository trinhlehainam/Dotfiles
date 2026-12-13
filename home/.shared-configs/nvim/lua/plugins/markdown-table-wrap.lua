-- https://github.com/ice345/markdown-table-wrap.nvim
return {
  'ice345/markdown-table-wrap.nvim',
  commit = 'd24b66b80ba43f93c1fbc80e9408acc71dc05fcc',
  -- Register Reader restore hooks even when no Markdown file is opened directly.
  event = 'SessionLoadPre',
  ft = 'markdown',
  opts = {},
  -- Remove these hooks after pinning the fix for https://github.com/ice345/markdown-table-wrap.nvim/issues/11.
  init = function()
    if vim.fn.exists('##BufModifiedSet') == 0 then
      vim.g.loaded_markdown_table_wrap = 1
    end
  end,
  config = function(_, opts)
    local setup = require('markdown-table-wrap').setup
    if vim.fn.exists('##BufModifiedSet') ~= 0 then
      setup(opts)
      return
    end

    local create_autocmd = vim.api.nvim_create_autocmd
    vim.api.nvim_create_autocmd = function(events, autocmd_opts)
      if vim.deep_equal(events, { 'BufModifiedSet', 'BufWritePost' }) then
        create_autocmd('OptionSet', {
          pattern = 'modified',
          group = autocmd_opts.group,
          callback = autocmd_opts.callback,
        })
        return create_autocmd('BufWritePost', autocmd_opts)
      end
      return create_autocmd(events, autocmd_opts)
    end

    local ok, err = pcall(setup, opts)
    vim.api.nvim_create_autocmd = create_autocmd
    if not ok then
      error(err, 0)
    end
  end,
}
