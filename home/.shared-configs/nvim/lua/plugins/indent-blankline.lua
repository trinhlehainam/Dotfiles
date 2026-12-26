return {
  'lukas-reineke/indent-blankline.nvim',
  main = 'ibl',
  ---@module "ibl"
  ---@type ibl.config
  opts = {
    exclude = { filetypes = { 'bigfile' } },
    indent = {
      char = '╎',
    },
  },
  config = function(_, opts)
    local ibl = require('ibl')

    -- ibl refreshes before Neovim draws the typed character, and every refresh makes Neovim redraw
    -- all visible lines. Typing within a line rarely moves a guide, so wait for a pause instead.
    -- ibl's `debounce` cannot do this: it still runs the first refresh at once, and a high value
    -- leaves wrong guides after indenting or pasting.
    local refresh = ibl.debounced_refresh
    local timer = assert(vim.uv.new_timer())
    local previous
    ibl.debounced_refresh = function(bufnr)
      if bufnr ~= vim.api.nvim_get_current_buf() then
        return refresh(bufnr)
      end

      -- A change in any of these can move guides or uncover lines without them: refresh at once.
      local line = vim.api.nvim_get_current_line()
      local current = {
        vim.api.nvim_get_current_win(),
        bufnr,
        vim.api.nvim_buf_line_count(bufnr),
        vim.fn.line('.'),
        vim.fn.line('w0'),
        line:match('^%s*'),
        line:find('%S') ~= nil,
      }
      local same_layout = vim.deep_equal(current, previous)
      previous = current
      if not same_layout or vim.fn.mode() ~= 'i' then
        return refresh(bufnr)
      end

      timer:start(
        200,
        0,
        vim.schedule_wrap(function()
          if vim.api.nvim_buf_is_valid(bufnr) then
            refresh(bufnr)
          end
        end)
      )
    end

    ibl.setup(opts)
  end,
}
