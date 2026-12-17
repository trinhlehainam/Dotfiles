local M = {}

local function ensure_lazy_installed()
  local lazypath = vim.fn.stdpath('data') .. '/lazy/lazy.nvim'
  if not vim.uv.fs_stat(lazypath) then
    local output = vim.fn.system({
      'git',
      'clone',
      '--filter=blob:none',
      'https://github.com/folke/lazy.nvim.git',
      '--branch=stable', -- latest stable release
      lazypath,
    })
    local exit_code = vim.v.shell_error
    if exit_code ~= 0 then
      error(('Failed to clone lazy.nvim (exit %d):\n%s'):format(exit_code, vim.trim(output)))
    end
  end
  vim.opt.rtp:prepend(lazypath)
end

---@return LazySpec
function M.default_specs()
  return {
    -- Detect tabstop and shiftwidth automatically
    { 'NMAC427/guess-indent.nvim', cond = not vim.g.vscode, opts = {} },

    {
      import = 'plugins',
      cond = function()
        return not vim.g.vscode
      end,
    },
  }
end

---@param opts? { specs?: LazySpec, config?: LazyConfig }
function M.setup(opts)
  opts = opts or {}

  ensure_lazy_installed()
  require('lazy').setup(vim.deepcopy(opts.specs or M.default_specs()), opts.config or {})
end

return M
