local buffer_utils = require('utils.buffer')
local common = require('utils.common')
local log = require('utils.log')
local project_json = require('configs.project.json')
local vscode_settings = require('configs.project.vscode_settings')

local M = {}

local TITLE = 'project-settings'
local VSCODE_SETTINGS = '.vscode/settings.json'
local BUFFER_INDENT_MANAGED_KEY = 'project_settings_indent_managed'

---@type table<string, dotfiles.project.FiletypeSettingsMap>
local filetype_settings_cache = {}

---@param key string
local function warn_ignored(key)
  log.warn(('Ignored unsupported key "%s" in %s'):format(key, VSCODE_SETTINGS), TITLE)
end

---@param filetype_settings dotfiles.project.FiletypeSettingsMap
---@param filetype string
---@return dotfiles.project.FiletypeSettings
local function merge_filetype_settings(filetype_settings, filetype)
  local merged = {}

  for _, key in ipairs(common.filetype_keys(filetype)) do
    merged = vim.tbl_extend('force', merged, filetype_settings[key] or {})
  end

  return merged
end

---@param filetype string
---@param raw any
---@param filetype_settings dotfiles.project.FiletypeSettingsMap
local function parse_filetype_settings_block(filetype, raw, filetype_settings)
  if type(raw) ~= 'table' then
    return
  end

  local editor_settings = type(raw.editor) == 'table' and raw.editor or raw
  local has_editor_keys = type(raw.editor) == 'table'
  if not has_editor_keys then
    for key in pairs(editor_settings) do
      if
        key == 'editor.insertSpaces'
        or key == 'editor.tabSize'
        or key == 'editor.detectIndentation'
        or key == 'editor.formatOnSave'
      then
        has_editor_keys = true
        break
      end
    end
  end

  if not has_editor_keys then
    return
  end

  local settings = {}
  for _, nested_key in ipairs(common.sorted_keys(editor_settings)) do
    local value = editor_settings[nested_key]

    if
      (nested_key == 'insertSpaces' or nested_key == 'editor.insertSpaces')
      and type(value) == 'boolean'
    then
      settings.insert_spaces = value
    elseif nested_key == 'tabSize' or nested_key == 'editor.tabSize' then
      -- Neovim's tabstop accepts integers from 1 through 9999.
      if type(value) == 'number' and value >= 1 and value <= 9999 and value % 1 == 0 then
        settings.tab_size = value
      else
        warn_ignored(('%s.editor.tabSize'):format(filetype))
      end
    elseif
      (nested_key == 'detectIndentation' or nested_key == 'editor.detectIndentation')
      and type(value) == 'boolean'
    then
      settings.detect_indentation = value
    elseif
      (nested_key == 'formatOnSave' or nested_key == 'editor.formatOnSave')
      and type(value) == 'boolean'
    then
      settings.format_on_save = value
    elseif type(raw.editor) == 'table' then
      warn_ignored(('%s.editor.%s'):format(filetype, nested_key))
    end
  end

  if next(settings) ~= nil then
    filetype_settings[filetype] =
      vim.tbl_extend('force', filetype_settings[filetype] or {}, settings)
  end
end

---@param root string
---@return dotfiles.project.FiletypeSettingsMap
local function load_filetype_settings(root)
  if filetype_settings_cache[root] then
    return filetype_settings_cache[root]
  end

  local raw = vscode_settings.read(root)
  local filetype_settings = {}

  -- Multi-language blocks share defaults. A single-language block wins
  -- for each key, regardless of the JSON decoder's table iteration order.
  for _, key in ipairs({
    'editor.insertSpaces',
    'editor.tabSize',
    'editor.detectIndentation',
    'editor.formatOnSave',
  }) do
    if raw[key] ~= nil then
      log.warn(
        ('Ignored top-level "%s" in %s. Use a language block such as [lua].'):format(
          key,
          VSCODE_SETTINGS
        ),
        TITLE
      )
    end
  end
  local single_language = {}
  for _, selector in ipairs(common.sorted_keys(raw)) do
    if type(selector) == 'string' and selector:match('^%[') then
      local languages = {}
      local rest = selector:gsub('%[([^%[%]]+)%]', function(language)
        table.insert(languages, vim.trim(language))
        return ''
      end)
      if rest == '' then
        local target = #languages == 1 and single_language or filetype_settings
        for _, language in ipairs(languages) do
          parse_filetype_settings_block(language, raw[selector], target)
        end
      end
    end
  end
  filetype_settings = vim.tbl_deep_extend('force', filetype_settings, single_language)

  filetype_settings_cache[root] = filetype_settings
  return filetype_settings
end

---@param root string|nil
---@param filetype string
---@return dotfiles.project.FiletypeSettings|nil
local function get_root_filetype_settings(root, filetype)
  if type(root) ~= 'string' or root == '' or type(filetype) ~= 'string' or filetype == '' then
    return nil
  end

  local merged = merge_filetype_settings(load_filetype_settings(root), filetype)
  if next(merged) == nil then
    return nil
  end

  return merged
end

---@param bufnr integer
---@param root string|nil
---@return dotfiles.project.FiletypeSettings|nil
---@return string
local function resolve_buffer_filetype_settings(bufnr, root)
  local filetype = vim.bo[bufnr].filetype

  return get_root_filetype_settings(root, filetype), filetype
end

local indent_options = { 'expandtab', 'tabstop', 'shiftwidth', 'softtabstop' }

---Only restore options this layer owned. EditorConfig handlers can set several
---options at once, so keep unrelated buffer values when replaying indentation.
local function restore_indent_options(bufnr, filetype, reset)
  local bo = vim.bo[bufnr]
  local properties = vim.b[bufnr].editorconfig
  local keep = {}
  for _, name in ipairs(indent_options) do
    if reset[name] then
      if filetype == '' then
        bo[name] = vim.go[name]
      else
        bo[name] = vim.filetype.get_option(filetype, name)
      end
    elseif type(properties) == 'table' then
      keep[name] = bo[name]
    end
  end
  if type(properties) == 'table' then
    for _, key in ipairs({ 'indent_style', 'indent_size', 'tab_width' }) do
      if properties[key] then
        require('editorconfig').properties[key](bufnr, properties[key], properties)
      end
    end
    for name, value in pairs(keep) do
      bo[name] = value
    end
  end
end

---@param bufnr integer
---@param root string|nil
local function sync_buffer_settings_for_root(bufnr, root)
  local settings, ft = resolve_buffer_filetype_settings(bufnr, root)
  local previous = vim.b[bufnr][BUFFER_INDENT_MANAGED_KEY]
  if not settings and not previous then
    return
  end

  settings = settings or {}
  local explicit = {
    expandtab = settings.insert_spaces,
    tabstop = settings.tab_size,
    shiftwidth = settings.tab_size,
    softtabstop = settings.tab_size,
  }
  local managed, reset = {}, {}
  for _, name in ipairs(indent_options) do
    if explicit[name] ~= nil or settings.detect_indentation == false then
      managed[name] = true
    end
    -- Older buffers recorded one boolean for all indentation settings.
    if
      explicit[name] == nil and (managed[name] or previous == true or (previous and previous[name]))
    then
      reset[name] = true
    end
  end
  if next(reset) then
    restore_indent_options(bufnr, ft, reset)
  end

  for name, value in pairs(explicit) do
    vim.bo[bufnr][name] = value
  end
  vim.b[bufnr][BUFFER_INDENT_MANAGED_KEY] = next(managed) and managed or nil
end

---@param bufnr integer
local function schedule_filetype_apply(bufnr)
  -- Run after the current autocmd stack so project-local settings win even if
  -- another `BufReadPost`/`BufWritePost` handler updates indentation later.
  vim.schedule(function()
    if vim.api.nvim_buf_is_loaded(bufnr) then
      M.apply_filetype_settings(bufnr)
    end
  end)
end

---@param bufnr integer
function M.apply_filetype_settings(bufnr)
  if buffer_utils.is_regular(bufnr) then
    sync_buffer_settings_for_root(bufnr, project_json.find_root(bufnr))
  elseif vim.b[bufnr].project_settings_root then
    sync_buffer_settings_for_root(bufnr, vim.b[bufnr].project_settings_root)
  end
end

---@param bufnr integer
---@param root string
function M.apply_filetype_settings_for_root(bufnr, root)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  -- Virtual buffers such as Diffview revisions have no filesystem name.
  vim.b[bufnr].project_settings_root = root
  sync_buffer_settings_for_root(bufnr, root)
end

function M.invalidate()
  filetype_settings_cache = {}
end

---@param bufnr integer
---@return boolean|nil
function M.get_filetype_format_on_save(bufnr)
  local filetype_settings = resolve_buffer_filetype_settings(bufnr, project_json.find_root(bufnr))
  if not filetype_settings then
    return nil
  end

  return filetype_settings.format_on_save
end

---@param group integer
function M.setup(group)
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    callback = function(args)
      M.apply_filetype_settings(args.buf)
    end,
  })

  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufFilePost', 'BufWritePost' }, {
    group = group,
    callback = function(args)
      schedule_filetype_apply(args.buf)
    end,
  })
end

return M
