local levels = vim.log.levels

local TITLE = 'Nvim Dotfiles'

---@param level number
---@return fun(msg: string, title?: string)
local function notify_fn(level)
  ---@param msg string
  ---@param title? string
  return function(msg, title)
    local function notify()
      vim.notify(msg, level, { title = title or TITLE })
    end
    vim.schedule(function()
      -- Noice loads on VeryLazy and clears what is on screen, so startup messages wait for it.
      -- VeryLazy never fires without a UI.
      if vim.g.lazy_did_setup and not vim.g.did_very_lazy and #vim.api.nvim_list_uis() > 0 then
        vim.api.nvim_create_autocmd('User', {
          pattern = 'VeryLazy',
          once = true,
          callback = vim.schedule_wrap(notify),
        })
      else
        notify()
      end
    end)
  end
end

return {
  info = notify_fn(levels.INFO),
  warn = notify_fn(levels.WARN),
  error = notify_fn(levels.ERROR),
}
