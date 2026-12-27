local M = {}

-- `vim.` as a word, not the end of `nvim.`.
M.word = '%f[%w_]vim%.'

---Runs on a worker thread, so it cannot use upvalues or the Neovim API.
---@param root string
---@param word string
---@return boolean
local function mentions(root, word)
  local uv = vim.uv
  -- Neovim waits for this thread when it exits, so stop after a second.
  local deadline = uv.hrtime() + 1e9
  local dirs, linked = { root }, {}
  for _, path in ipairs(dirs) do
    -- Read in batches: fs_scandir() cannot be stopped inside a huge directory.
    local dir = uv.fs_opendir(path, nil, 256)
    local entries = dir and dir:readdir()
    while entries do
      for _, entry in ipairs(entries) do
        local name, found = path .. '/' .. entry.name, false
        local kind = entry.type
        local link = kind == 'link'
        if link then
          -- Opening a pipe can block past the deadline and hold up Neovim's exit.
          local target = uv.fs_stat(name)
          kind = target and target.type
        end
        if kind == 'file' and name:sub(-4) == '.lua' then
          local file = io.open(name, 'rb')
          if file then
            found = (file:read(262144) or ''):find(word) ~= nil
            file:close()
          end
        elseif kind == 'directory' and entry.name ~= '.git' and entry.name ~= 'node_modules' then
          -- Search each link target once, so that loops end.
          local target = link and uv.fs_realpath(name)
          if not link or target and not linked[target] then
            dirs[#dirs + 1] = target or name
            linked[target or name] = true
          end
        end
        if found or uv.hrtime() > deadline then
          dir:closedir()
          return found
        end
      end
      entries = dir:readdir()
    end
    if dir then
      dir:closedir()
    end
  end
  return false
end

function M.setup()
  ---Menu requests left per client. They are limited because a slow, empty answer is
  ---server work too, and would lead to the next request.
  local retries = {} ---@type table<integer, integer>
  -- Lazydev shares one workspace object per client and root. A second root
  -- needs its own scan, without resetting the client's completion budget.
  local scanned = setmetatable({}, { __mode = 'k' })
  local group = vim.api.nvim_create_augroup('dotfiles-lua-runtime', { clear = true })

  -- lazydev has no public way to add a library to one workspace. If its internals
  -- change, load the runtime in every workspace, which is its default.
  local function try(callback)
    if not pcall(callback) then
      require('lazydev').setup({ runtime = vim.env.VIMRUNTIME })
    end
  end

  -- lua_ls also checks unopened files, so one of them using `vim` is enough to need
  -- Neovim's types.
  vim.api.nvim_create_autocmd('LspAttach', {
    group = group,
    callback = function(event)
      try(function()
        for _, workspace in ipairs(require('lazydev.workspace').for_buf(event.buf)) do
          if not scanned[workspace] and vim.uv.fs_stat(workspace.root) then
            scanned[workspace] = true
            retries[workspace.client_id] = retries[workspace.client_id] or 5
            local work = vim.uv.new_work(mentions, function(found)
              if found then
                vim.schedule(function()
                  try(function()
                    workspace:add(vim.env.VIMRUNTIME)
                  end)
                end)
              end
            end)
            work:queue(workspace.root, M.word)
          end
        end
      end)
    end,
  })

  -- blink.cmp keeps the answer lua_ls gave before it had the types. Until a menu has
  -- opened after `vim.`, ask again whenever the server finishes some work.
  local function after_vim()
    local column = vim.api.nvim_win_get_cursor(0)[2]
    return vim.api.nvim_get_current_line():sub(1, column):find(M.word .. '[%w_.]*$')
  end
  vim.api.nvim_create_autocmd('LspProgress', {
    group = group,
    pattern = 'end',
    callback = function(event)
      local id = event.data.client_id
      if
        (retries[id] or 0) > 0
        and vim.lsp.buf_is_attached(0, id)
        and vim.fn.mode() == 'i'
        and after_vim()
      then
        retries[id] = retries[id] - 1
        -- Naming providers starts a new completion instead of reusing the old answer.
        pcall(function()
          require('blink.cmp').show({ providers = { 'lsp' } })
        end)
      end
    end,
  })
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'BlinkCmpMenuOpen',
    callback = function()
      for _, client in ipairs(after_vim() and vim.lsp.get_clients({ bufnr = 0 }) or {}) do
        retries[client.id] = 0
      end
    end,
  })
end

return M
