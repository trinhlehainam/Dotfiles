local lint = require('lint')
local log = require('utils.log')
local common = require('utils.common')
local project = require('configs.project')
local registry = require('configs.lsp')
local linters_by_ft = registry.linters
local lint_on_save_by_ft = registry.lint_on_save

lint.linters_by_ft = linters_by_ft

-- Markuplint's documented config names. package.json is checked separately.
local markuplint_configs = {
  '.markuplintrc',
  '.markuplintrc.json',
  '.markuplintrc.jsonc',
  '.markuplintrc.yaml',
  '.markuplintrc.yml',
  '.markuplintrc.js',
  '.markuplintrc.cjs',
  '.markuplintrc.mjs',
  '.markuplintrc.ts',
  'markuplint.config.js',
  'markuplint.config.cjs',
  'markuplint.config.mjs',
  'markuplint.config.ts',
  'markuplint.config.jsonc',
}

local enabled = true
local group = vim.api.nvim_create_augroup('nvim-lint', { clear = true })
-- Only the latest save in a buffer may start Markuplint or clear its diagnostics.
local pending = {}

---Use an exact filetype match, otherwise merge components (e.g. yaml.ansible).
---@param filetype string
---@return string[]
local function resolve_base_linters(filetype)
  local exact = linters_by_ft[filetype]
  if exact then
    return vim.deepcopy(exact)
  end

  local merged = {}
  for _, part in ipairs(vim.split(filetype, '.', { plain = true })) do
    merged = common.merge_unique_strings(merged, linters_by_ft[part] or {})
  end

  return merged
end

---An exact policy wins; otherwise any component's false disables automatic linting.
---@param filetype string
---@return boolean? policy Nil leaves the default policy unchanged.
local function resolve_base_lint_on_save(filetype)
  if lint_on_save_by_ft[filetype] ~= nil then
    return lint_on_save_by_ft[filetype]
  end

  local lint_on_save = nil
  for _, part in ipairs(vim.split(filetype, '.', { plain = true })) do
    local value = lint_on_save_by_ft[part]
    if value ~= nil then
      if lint_on_save == nil then
        lint_on_save = value
      else
        lint_on_save = lint_on_save and value
      end
    end
  end

  return lint_on_save
end

---Project linters extend language defaults without duplicates.
---@param bufnr integer
---@return string[] linters
---@return string[] project_linters
local function linters_for_buf(bufnr)
  local project_linters = project.get_project_linters(bufnr)
  return common.merge_unique_strings(resolve_base_linters(vim.bo[bufnr].filetype), project_linters),
    project_linters
end

---Project policy overrides language policy; default to enabled.
---@param bufnr integer
---@return boolean
local function lint_on_save_enabled(bufnr)
  local tooling_lint_on_save = project.get_tooling_lint_on_save(bufnr)
  if tooling_lint_on_save ~= nil then
    return tooling_lint_on_save
  end

  local base_lint_on_save = resolve_base_lint_on_save(vim.bo[bufnr].filetype)
  if base_lint_on_save ~= nil then
    return base_lint_on_save
  end

  return true
end

---Run in the written buffer because lint.try_lint uses the current buffer.
---@param bufnr integer
---@param names string[]
---@param accept? fun(linter: lint.Linter): boolean
local function run_linters(bufnr, names, accept)
  vim.api.nvim_buf_call(bufnr, function()
    -- Skip missing executables during first-use installation; preserve other errors.
    lint.try_lint(names, {
      filter = function(linter)
        local cmd = type(linter.cmd) == 'function' and linter.cmd() or linter.cmd
        return vim.fn.executable(cmd) == 1 and (not accept or accept(linter))
      end,
    })
  end)
end

---Without a config Markuplint starts, then ignores every file except HTML.
---@param bufnr integer
local function lint_configured_markuplint(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  local request = {}
  pending[bufnr] = request
  require('utils.tool_root').is_configured(
    path,
    markuplint_configs,
    'markuplint',
    function(configured)
      if pending[bufnr] ~= request then
        return
      end
      pending[bufnr] = nil
      if not vim.api.nvim_buf_is_loaded(bufnr) or vim.api.nvim_buf_get_name(bufnr) ~= path then
        return
      end
      if configured then
        run_linters(bufnr, { 'markuplint' })
      else
        -- An earlier run may have left diagnostics from a config that is now gone.
        vim.diagnostic.reset(lint.get_namespace('markuplint'), bufnr)
      end
    end
  )
end

---@param bufnr integer
local function auto_lint(bufnr)
  pending[bufnr] = nil
  if not enabled then
    return
  end

  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  if not lint_on_save_enabled(bufnr) then
    return
  end

  local ft_linters, project_linters = linters_for_buf(bufnr)
  if #ft_linters == 0 then
    return
  end

  local listed = vim.list_contains(project_linters, 'markuplint')
  local html = vim.api.nvim_buf_get_name(bufnr):lower():match('%.html?$')
  run_linters(bufnr, ft_linters, function(linter)
    if linter.name ~= 'markuplint' or listed or html then
      return true
    end
    -- Project tooling can replace the arguments, for example to pass --config.
    if not vim.deep_equal(linter.args, require('lint.linters.markuplint').args) then
      return true
    end
    lint_configured_markuplint(bufnr)
    return false
  end)
end

vim.api.nvim_create_autocmd('BufWritePost', {
  group = group,
  callback = function(args)
    auto_lint(args.buf)
  end,
})

vim.api.nvim_create_autocmd('BufUnload', {
  group = group,
  callback = function(args)
    pending[args.buf] = nil
  end,
})

---@param name string
---@param fn string|fun(args: vim.api.keyset.create_user_command.command_args)
---@param opts vim.api.keyset.user_command
local function create_user_command(name, fn, opts)
  -- E174 means the command already exists after a reload.
  local ok, err = pcall(vim.api.nvim_create_user_command, name, fn, opts)
  if not ok and not tostring(err):match('E174') then
    log.warn(('Failed to create command :%s: %s'):format(name, tostring(err)), 'nvim-lint')
  end
end

create_user_command('Lint', function()
  local bufnr = vim.api.nvim_get_current_buf()
  pending[bufnr] = nil
  local ft_linters = linters_for_buf(bufnr)
  if #ft_linters == 0 then
    return
  end

  lint.try_lint(ft_linters)
end, { desc = 'Run linters for current buffer' })

---@param value boolean
local function set_enabled(value)
  enabled = value
  if not enabled then
    pending = {}
  end
  log.info('Auto linting ' .. (enabled and 'enabled' or 'disabled'), 'nvim-lint')
end

create_user_command('LintEnable', function()
  set_enabled(true)
end, { desc = 'Enable auto linting globally' })

create_user_command('LintDisable', function()
  set_enabled(false)
end, { desc = 'Disable auto linting globally' })

create_user_command('LintToggle', function()
  set_enabled(not enabled)
end, { desc = 'Toggle auto linting globally' })
