describe('lualine diff counts', function()
  local original, options, bufnr, other

  before_each(function()
    original = package.loaded.lualine
    package.loaded.lualine = {
      refresh = function() end,
      setup = function(opts)
        options = opts
      end,
    }
    dofile(vim.g.project_settings_test_repo_root .. '/lua/plugins/lualine.lua').config()
    bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(bufnr)
  end)

  after_each(function()
    vim.api.nvim_del_augroup_by_name('dotfiles-statusline-diff')
    package.loaded.lualine = original
    for _, buf in pairs({ bufnr, other }) do
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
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

  describe('for files over the gitsigns limit', function()
    local module = 'lualine.components.branch.git_branch'
    local system, branch, jobs, dir

    before_each(function()
      dir = vim.fn.tempname()
      vim.fn.mkdir(dir, 'p')
      vim.fn.writefile({ 'index' }, dir .. '/index')
      branch = package.loaded[module]
      package.loaded[module] = {
        find_git_dir = function()
          return dir
        end,
      }
      system, jobs = vim.system, {}
      vim.system = function(cmd, opts, done)
        table.insert(jobs, { cmd = cmd, stdout = opts.stdout, done = done })
      end
      vim.api.nvim_buf_set_name(bufnr, dir .. '/dump [1].sql')
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.fn['repeat']({ 'row' }, 40001))
      vim.api.nvim_exec_autocmds('BufReadPost', { buffer = bufnr })
    end)

    after_each(function()
      vim.system, package.loaded[module] = system, branch
      vim.fn.delete(dir, 'rf')
    end)

    it('cache saved counts across switches and invalidate them on staging', function()
      assert.equals(1, #jobs)
      local job = jobs[1]
      assert.equals('dump [1].sql', job.cmd[#job.cmd])
      assert.is_true(vim.tbl_contains(job.cmd, '--literal-pathspecs'))
      job.stdout(nil, 'diff --git a b\n@@ -2 +')
      job.stdout(nil, '2,3 @@\n-a\n+b\n+c\n+d\n@@ -10,1 +11,0 @@\n-old\n')
      job.done({ code = 0 })
      assert.is_true(vim.wait(1000, function()
        return counts() ~= nil
      end))
      assert.same({ added = 2, modified = 1, removed = 1 }, counts())
      other = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_set_current_buf(other)
      assert.is_nil(counts())
      vim.api.nvim_set_current_buf(bufnr)
      assert.equals(1, #jobs)
      vim.fn.writefile({ 'changed index' }, dir .. '/index')
      vim.api.nvim_exec_autocmds('FocusGained', {})
      assert.equals(2, #jobs)
      assert.is_nil(counts())
      jobs[2].done({ code = 0 })
      vim.api.nvim_exec_autocmds('CursorHold', { buffer = bufnr })
      assert.equals(2, #jobs)
    end)

    local function finish(job, result)
      job.done(result)
      local drained = false
      vim.schedule(function()
        drained = true
      end)
      assert.is_true(vim.wait(1000, function()
        return drained
      end))
    end

    local function idle()
      vim.api.nvim_exec_autocmds('CursorHold', { buffer = bufnr })
    end

    it('retry a failed diff and cache the next success', function()
      finish(jobs[1], { code = 128 })
      idle()
      assert.equals(2, #jobs)
      jobs[2].stdout(nil, 'patch\n@@ -0,0 +1 @@\n+new\n')
      finish(jobs[2], { code = 0 })
      assert.equals(1, counts().added)
      idle()
      assert.equals(2, #jobs)
    end)

    it('limit retries after a timeout or launch error until a write', function()
      finish(jobs[1], { code = 124 })
      local start, attempts = vim.system, 0
      vim.system = function()
        attempts = attempts + 1
        error('Git unavailable')
      end
      for _ = 1, 5 do
        idle()
      end
      assert.equals(2, attempts)
      vim.system = start
      vim.api.nvim_exec_autocmds('BufWritePost', { buffer = bufnr })
      assert.equals(2, #jobs)
      finish(jobs[2], { code = 0 })
      idle()
      assert.equals(2, #jobs)
      assert.is_nil(counts())
    end)

    it('ignore a slow diff after another write', function()
      vim.api.nvim_exec_autocmds('BufWritePost', { buffer = bufnr })
      assert.equals(2, #jobs)
      jobs[2].stdout(nil, 'patch\n@@ -0,0 +1,5 @@\n+new\n')
      jobs[2].done({ code = 0 })
      jobs[1].stdout(nil, 'patch\n@@ -0,0 +1 @@\n+old\n')
      finish(jobs[1], { code = 0 })
      assert.same({ added = 5, modified = 0, removed = 0 }, counts())
    end)
  end)

  it('stay beside the branch and the diagnostics', function()
    local names = vim.tbl_map(function(component)
      return type(component) == 'table' and component[1] or component
    end, options.sections.lualine_b)
    assert.same({ 'branch', 'diff', 'diagnostics' }, names)
  end)
end)
