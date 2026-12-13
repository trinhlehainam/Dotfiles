local levels = vim.log.levels

local TITLE = 'Nvim Dotfiles'

---@param level number
---@return fun(msg: string, title?: string)
local function notify_fn(level)
  ---@param msg string
  ---@param title? string
  return function(msg, title)
    title = title or TITLE
    vim.schedule(function()
      local ok, notify = pcall(require, 'notify')
      if ok and notify then
        notify(msg, level, { title = title })
        return
      end

      -- LuaJIT can cache a loader error. Allow the next notification to retry.
      package.loaded.notify = nil
      vim.notify(('[%s] %s'):format(title, msg), level)
    end)
  end
end

return {
  info = notify_fn(levels.INFO),
  warn = notify_fn(levels.WARN),
  error = notify_fn(levels.ERROR),
}
