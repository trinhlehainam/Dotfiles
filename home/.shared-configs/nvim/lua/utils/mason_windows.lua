-- Mason 2.3.1 discards uv.fs_rename's error and advances cwd to the destination
-- even when Windows still has a handle open in staging. Intervene only when the
-- source survives that move. Keep Mason's own locking, linking and receipt order.
local Context = require('mason-core.installer.context')
local fs = require('mason-core.fs')
local async = require('mason-core.async')
local promote = Context.promote_cwd

function Context:promote_cwd()
  local staging = self.cwd:get()
  promote(self)
  local destination = self.cwd:get()
  if staging == destination or not vim.uv.fs_lstat(staging) then
    return
  end

  -- On failure or cancellation Mason cleans up cwd. Never point it at a
  -- destination that another process might have created during a retry.
  self.cwd:set(staging)
  local failure
  for _, delay in ipairs({ 50, 100, 250, 500, 1000 }) do
    async.sleep(delay)
    local _, err, code = vim.uv.fs_lstat(destination)
    assert(code == 'ENOENT', err or 'Mason destination already exists: ' .. destination)
    local moved, reason = pcall(fs.async.rename, staging, destination)
    if moved then
      self.cwd:set(destination)
      return
    end
    failure = tostring(reason)
    if not failure:match('^EPERM:') and not failure:match('^EBUSY:') then
      break
    end
  end
  error(failure, 0)
end
