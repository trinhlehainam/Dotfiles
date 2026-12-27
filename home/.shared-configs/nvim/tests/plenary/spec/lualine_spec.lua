describe('lualine diff counts', function()
  local original, options, bufnr, other

  before_each(function()
    original = package.loaded.lualine
    package.loaded.lualine = {
      setup = function(opts)
        options = opts
      end,
    }
    dofile(vim.g.project_settings_test_repo_root .. '/lua/plugins/lualine.lua').config()
    bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(bufnr)
  end)

  after_each(function()
    package.loaded.lualine = original
    for _, buf in pairs({ bufnr, other }) do
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    other = nil
  end)

  local function counts()
    for _, component in ipairs(options.sections.lualine_b or {}) do
      if type(component) == 'table' and component[1] == 'diff' and component.source then
        return component.source()
      end
    end
    error('the diff component has no source, so lualine would start git')
  end

  it('come from gitsigns in the current buffer', function()
    vim.b[bufnr].gitsigns_status_dict = { head = 'main', added = 2, changed = 1, removed = 3 }
    assert.same({ added = 2, modified = 1, removed = 3 }, counts())
    other = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(other)
    assert.is_nil(counts())
  end)

  it('are empty where gitsigns knows only the branch', function()
    vim.b[bufnr].gitsigns_status_dict = { head = 'main', root = '/repo', gitdir = '/repo/.git' }
    assert.same({}, counts())
  end)

  it('stay beside the branch and the diagnostics', function()
    local names = vim.tbl_map(function(component)
      return type(component) == 'table' and component[1] or component
    end, options.sections.lualine_b)
    assert.same({ 'branch', 'diff', 'diagnostics' }, names)
  end)
end)
