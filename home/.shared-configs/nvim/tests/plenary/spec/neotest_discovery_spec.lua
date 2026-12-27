describe('neotest discovery', function()
  local modules = { 'neotest', 'neotest-plenary', 'configs.lsp' }
  local saved, project, filter_dir

  before_each(function()
    saved = {}
    for _, name in ipairs(modules) do
      saved[name] = package.loaded[name]
    end
    package.loaded['neotest-plenary'] = {}
    package.loaded['configs.lsp'] = {
      get_neotest_adapters = function()
        return {}
      end,
    }
    package.loaded['neotest'] = {
      setup = function(opts)
        filter_dir = opts.discovery.filter_dir
      end,
    }
    dofile(vim.g.project_settings_test_repo_root .. '/lua/plugins/neotest.lua').config()
    project = vim.fn.tempname()
  end)

  after_each(function()
    vim.fn.delete(project, 'rf')
    for _, name in ipairs(modules) do
      package.loaded[name] = saved[name]
    end
  end)

  local function scans(rel_path, composer)
    local dir = vim.fs.joinpath(project, rel_path)
    vim.fn.mkdir(dir, 'p')
    if composer then
      vim.fn.writefile({ '<?php' }, vim.fs.joinpath(dir, 'autoload.php'))
      vim.fn.mkdir(vim.fs.joinpath(dir, 'composer'), 'p')
      vim.fn.writefile({ '<?php' }, vim.fs.joinpath(dir, 'composer', 'autoload_real.php'))
    end
    return filter_dir(vim.fs.basename(rel_path), rel_path, project)
  end

  it('skips Composer packages, also in a nested project', function()
    assert.is_false(scans('vendor', true))
    assert.is_false(scans('services/api/vendor', true))
  end)

  it("scans the project's own folders, including one named vendor", function()
    assert.is_true(scans('tests/vendor', false))
    assert.is_true(scans('tests', false))
    assert.is_true(scans('src', true))
  end)

  it('discovers tests in vendor folders with a handwritten autoloader', function()
    local dir = vim.fs.joinpath(project, 'tests', 'vendor')
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({ '<?php' }, vim.fs.joinpath(dir, 'autoload.php'))
    assert.is_true(scans('tests/vendor', false))
  end)
end)
