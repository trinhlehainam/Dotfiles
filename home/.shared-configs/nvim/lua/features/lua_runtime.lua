local M = {}

-- `vim.` as a word, not the end of `nvim.`.
M.word = '%f[%w_]vim%.'

---Runs on a libuv worker thread, so it cannot use upvalues or the Neovim API.
---Breadth first: a config's own files come before deep vendored trees.
---@param root string
---@param word string
---@return boolean
local function mentions(root, word)
  local uv = vim.uv
  -- Neovim waits for this thread when it exits, so stop after a second.
  local deadline = uv.hrtime() + 1e9
  local dirs, depths, index = { root }, { 0 }, 1
  while dirs[index] do
    local path, depth = dirs[index], depths[index]
    index = index + 1
    -- Read in batches: fs_scandir() cannot be stopped inside a huge directory.
    local dir = uv.fs_opendir(path, nil, 256)
    local entries = dir and dir:readdir()
    while entries do
      for _, entry in ipairs(entries) do
        local name, kind = entry.name, entry.type
        if uv.hrtime() > deadline then
          dir:closedir()
          return false
        elseif kind == 'directory' and depth < 8 and name ~= '.git' and name ~= 'node_modules' then
          dirs[#dirs + 1], depths[#depths + 1] = path .. '/' .. name, depth + 1
        elseif kind == 'file' and name:sub(-4) == '.lua' then
          local file = io.open(path .. '/' .. name, 'rb')
          local text = file and file:read(262144)
          if file then
            file:close()
          end
          if text and text:find(word) then
            dir:closedir()
            return true
          end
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

---lua_ls also checks unopened files, so one of them using `vim` is enough to need
---Neovim's types. Look once per workspace, without blocking the editor.
---@param root string
---@param callback fun() Called when a Lua file mentions `vim.`.
function M.detect(root, callback)
  if vim.uv.fs_stat(root .. '/lua') then
    return callback()
  end
  local work = vim.uv.new_work(mentions, function(found)
    if found then
      vim.schedule(callback)
    end
  end)
  work:queue(root, M.word)
end

---blink.cmp keeps the answer lua_ls gave before it had the types. Ask again once.
---@param client_id integer
local function refresh_menu(client_id)
  local buf, cursor = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local group = vim.api.nvim_create_augroup('dotfiles-lua-runtime-menu', { clear = true })
  local function stop()
    pcall(vim.api.nvim_del_augroup_by_id, group)
  end
  -- A menu that opened meanwhile, and anything the user did with it, takes precedence.
  vim.api.nvim_create_autocmd(
    'User',
    { group = group, pattern = 'BlinkCmpMenuOpen', callback = stop }
  )
  vim.api.nvim_create_autocmd('InsertLeave', { group = group, callback = stop })
  vim.api.nvim_create_autocmd('LspProgress', {
    group = group,
    pattern = 'end',
    callback = function(event)
      if event.data.client_id ~= client_id then
        return
      end
      local now = vim.api.nvim_win_get_cursor(0)
      local before = vim.api.nvim_get_current_line():sub(1, now[2])
      if
        vim.api.nvim_get_current_buf() ~= buf
        or now[1] ~= cursor[1]
        or not before:find(M.word .. '[%w_.]*$')
      then
        return stop()
      end
      -- Naming providers starts a new completion instead of reusing the old answer.
      require('blink.cmp').show({ providers = { 'lsp' } })
    end,
  })
end

function M.setup()
  local checked = {} ---@type table<lazydev.Workspace, 'loaded'|'waiting'>
  local runtime = vim.fs.normalize(vim.uv.fs_realpath(vim.env.VIMRUNTIME) or vim.env.VIMRUNTIME)
    .. '/lua'
  local group = vim.api.nvim_create_augroup('dotfiles-lua-runtime', { clear = true })

  vim.api.nvim_create_autocmd('LspAttach', {
    group = group,
    callback = function(event)
      for _, workspace in ipairs(require('lazydev.workspace').for_buf(event.buf)) do
        if not checked[workspace] and vim.uv.fs_stat(workspace.root) then
          checked[workspace] = 'waiting'
          M.detect(workspace.root, function()
            checked[workspace] = 'loaded'
            workspace:add(vim.env.VIMRUNTIME)
          end)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd('LspProgress', {
    group = group,
    pattern = 'begin',
    callback = function(event)
      if vim.fn.mode() ~= 'i' then
        return
      end
      for _, workspace in ipairs(require('lazydev.workspace').for_buf(0)) do
        if
          workspace.client_id == event.data.client_id
          and checked[workspace] == 'waiting'
          and vim.list_contains(workspace.library, runtime)
        then
          checked[workspace] = 'loaded'
          refresh_menu(event.data.client_id)
        end
      end
    end,
  })
end

return M
