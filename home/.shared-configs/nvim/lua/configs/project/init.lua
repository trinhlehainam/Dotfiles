local log = require('utils.log')
local detector = require('configs.project.detector')
local options = require('configs.project.options')
local project_json = require('configs.project.json')
local tooling = require('configs.project.tooling')
local vscode_settings = require('configs.project.vscode_settings')

local M = {}

local TITLE = 'project-settings'
local setup_done = false

local function create_reload_command()
  local ok, err = pcall(vim.api.nvim_create_user_command, 'ProjectSettingsReload', function()
    project_json.invalidate()
    vscode_settings.invalidate()
    detector.invalidate()
    options.invalidate()
    tooling.invalidate()

    -- Refresh open buffers after invalidation so filetype associations and
    -- buffer-local editor options reflect the new JSON immediately.
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        detector.redetect_filetype(bufnr)
        options.apply_filetype_settings(bufnr)
      end
    end

    local message = 'Project settings reloaded'
    if #vim.lsp.get_clients() > 0 then
      message = message .. '; restart LSP clients to reload local server settings'
    end
    log.info(message, TITLE)
  end, { desc = 'Reload project-local JSON settings' })

  if not ok and not tostring(err):match('E174') then
    log.warn(('Failed to create :ProjectSettingsReload: %s'):format(tostring(err)), TITLE)
  end
end

function M.setup()
  if setup_done or vim.g.vscode then
    return
  end

  create_reload_command()
  local group = vim.api.nvim_create_augroup('project-settings', { clear = true })
  -- Buffer settings outlast the cache. BufNew runs before Neovim's own
  -- BufNewFile detector. BufNewFile also covers buffers created ahead of time.
  local refresh_events = { 'BufNew', 'BufReadPre', 'BufNewFile', 'BufFilePost', 'BufWritePre' }
  vim.api.nvim_create_autocmd(refresh_events, {
    group = group,
    callback = project_json.forget_roots,
  })
  detector.setup(group)
  options.setup(group)
  setup_done = true
end

M.get_project_formatters = tooling.get_formatters
M.get_project_linters = tooling.get_linters
M.get_editor_format_on_save = options.get_filetype_format_on_save
M.get_tooling_format_on_save = tooling.get_format_on_save
M.get_tooling_lint_on_save = tooling.get_lint_on_save

return M
