local buffer_utils = require('utils.buffer')
local log = require('utils.log')
local project_json = require('configs.project.json')
local vscode_settings = require('configs.project.vscode_settings')

local M = {}

local TITLE = 'project-settings'
local VSCODE_SETTINGS = '.vscode/settings.json'
local BUFFER_FILETYPE_MANAGED_KEY = 'project_settings_filetype_managed'

---@type table<string, dotfiles.project.FilesAssociationPattern[]>
local files_associations_cache = {}

---@param bufnr integer
---@return boolean
local function is_filetype_managed(bufnr)
  return vim.b[bufnr][BUFFER_FILETYPE_MANAGED_KEY] == true
end

---@param bufnr integer
---@param managed boolean
local function set_filetype_managed(bufnr, managed)
  vim.b[bufnr][BUFFER_FILETYPE_MANAGED_KEY] = managed or nil
end

---@param key string
local function warn_ignored(key)
  log.warn(('Ignored unsupported key "%s" in %s'):format(key, VSCODE_SETTINGS), TITLE)
end

---@param glob string
---@return integer
local function association_priority(glob)
  -- Preserve exact basename > other glob > simple extension precedence.
  if not glob:find('[/*?%[%]{}]') then
    return 3
  end
  if glob:match('^%*%.[^.*?%[%]{}/]+$') then
    return 1
  end
  return 2
end

---@param root string
---@return dotfiles.project.FilesAssociationPattern[]
local function load_files_associations(root)
  if files_associations_cache[root] then
    return files_associations_cache[root]
  end

  local raw = vscode_settings.read(root)['files.associations']
  local associations = {}
  if raw ~= nil and type(raw) ~= 'table' then
    warn_ignored('files.associations')
  elseif type(raw) == 'table' then
    for glob, filetype in vim.spairs(raw) do
      if
        type(glob) == 'string'
        and type(filetype) == 'string'
        and filetype:match('^[a-zA-Z0-9_.-]+$')
      then
        local normalized = glob:gsub('\\', '/')
        local ok, matcher = pcall(vim.glob.to_lpeg, normalized)
        if ok and matcher then
          table.insert(associations, {
            filetype = filetype,
            has_slash = normalized:find('/') ~= nil,
            matcher = matcher,
            raw = normalized,
            priority = association_priority(normalized),
          })
        else
          warn_ignored('files.associations.' .. glob)
        end
      else
        warn_ignored('files.associations.' .. tostring(glob))
      end
    end
  end

  table.sort(associations, function(left, right)
    if left.priority ~= right.priority then
      return left.priority > right.priority
    end
    if #left.raw ~= #right.raw then
      return #left.raw > #right.raw
    end
    return left.raw > right.raw
  end)
  files_associations_cache[root] = associations
  return associations
end

---@param path string
---@return string|nil
local function resolve_project_filetype(path)
  local root = project_json.find_root_for_path(path)
  if not root then
    return nil
  end

  local relative = vim.fs.relpath(root, path)
  if not relative then
    return nil
  end
  relative = relative:gsub('\\', '/')
  local basename = vim.fs.basename(relative)
  for _, association in ipairs(load_files_associations(root)) do
    local candidate = association.has_slash and relative or basename
    if association.matcher:match(candidate) then
      return association.filetype
    end
  end
end

---@param bufnr integer
local function update_buffer_filetype_state(bufnr)
  local project_filetype = resolve_project_filetype(vim.api.nvim_buf_get_name(bufnr))
  set_filetype_managed(
    bufnr,
    project_filetype ~= nil and project_filetype == vim.bo[bufnr].filetype
  )
end

---@param bufnr integer
function M.redetect_filetype(bufnr)
  -- Keep Snacks' large-file protection when project associations are reapplied.
  if not buffer_utils.is_regular(bufnr) or vim.bo[bufnr].filetype == 'bigfile' then
    return
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then
    return
  end

  local project_filetype = resolve_project_filetype(name)
  if not project_filetype and not is_filetype_managed(bufnr) then
    return
  end

  local detected, on_detect = project_filetype, nil
  if not detected then
    detected, on_detect = vim.filetype.match({ buf = bufnr, filename = name })
  end
  if on_detect then
    on_detect(bufnr)
  end
  if vim.bo[bufnr].filetype ~= (detected or '') then
    vim.bo[bufnr].filetype = detected or ''
  end
  set_filetype_managed(bufnr, project_filetype ~= nil)
end

function M.invalidate()
  files_associations_cache = {}
end

-- Let size-based protection win even for a project association. Asking Neovim
-- preserves the installed detector's own thresholds and file checks.
local matching_native = false
local function match_association(path, bufnr)
  if matching_native then
    return
  end
  -- Neovim can call this matcher before our BufNewFile handler, even for a
  -- buffer created much earlier with :badd. The first FileType must be correct.
  if bufnr and bufnr >= 0 and vim.bo[bufnr].filetype == '' then
    project_json.forget_roots()
  end
  local ft = resolve_project_filetype(path)
  if not ft or not bufnr or bufnr < 0 or vim.bo[bufnr].filetype == 'bigfile' then
    return ft
  end

  matching_native = true
  local ok, native_ft, on_detect = pcall(vim.filetype.match, { filename = path, buf = bufnr })
  matching_native = false
  if ok and native_ft == 'bigfile' then
    return native_ft, on_detect
  end
  return ft
end

---@param group integer
function M.setup(group)
  -- Snacks uses '.*'. Identical keys in vim.filetype.add replace each other.
  vim.filetype.add({
    pattern = {
      ['.+'] = { match_association, { priority = math.huge } },
    },
  })

  -- Builtin exact filename entries precede pattern matchers, so apply project
  -- associations after detection as well (for example, CMakeLists.txt).
  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufFilePost' }, {
    group = group,
    callback = function(args)
      M.redetect_filetype(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    callback = function(args)
      update_buffer_filetype_state(args.buf)
    end,
  })
end

return M
