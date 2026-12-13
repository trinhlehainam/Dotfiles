local child = require('child_nvim')

describe('Easy Dotnet activation', function()
  local function check_bootstrap(kind, startup)
    local root = vim.g.project_settings_test_repo_root
    local plugins = vim.fn.stdpath('data') .. '/lazy'
    local dotnet_dir = vim.env.EASY_DOTNET_DIR or (plugins .. '/easy-dotnet.nvim')
    local init = string.format(
      [=[
local root, dotnet_dir, kind, startup = %q, %q, %q, %s
local temp = vim.env.NVIM_TEST_ROOT
local spec = dofile(root .. '/lua/plugins/easy-dotnet.lua')
spec.dir = dotnet_dir
spec.dependencies = nil
spec.config = function()
  require('easy-dotnet.cs-mappings').auto_bootstrap_namespace('file_scoped')
end
local options = dofile(vim.env.NVIM_TEST_RUNNER).lazy_options()
options.pkg = { enabled = false }
require('lazy').setup({ spec }, options)
if kind == 'existing' then
  vim.fn.writefile({}, temp .. '/First.cs')
  vim.fn.writefile({}, temp .. '/Second.cs')
elseif kind == 'unrelated' then
  vim.fn.writefile({}, temp .. '/notes.txt')
end
function _G.nvim_test_check()
  local plugin = require('lazy.core.config').plugins['easy-dotnet.nvim']
  if kind == 'unrelated' then
    assert(not plugin._.loaded, 'unrelated startup files must leave Easy Dotnet lazy')
    return
  end
  if not startup then
    vim.fn.writefile({}, temp .. '/unrelated.txt')
    vim.cmd.edit(temp .. '/unrelated.txt')
    assert(not plugin._.loaded, 'unrelated files must leave Easy Dotnet lazy')
  end
  for _, name in ipairs({ 'First.cs', 'Second.cs' }) do
    if not startup or name ~= 'First.cs' then
      vim.cmd.edit(temp .. '/' .. name)
    end
    if kind == 'new' then
      vim.cmd.write()
    end
    assert(plugin._.loaded, 'C# files must activate Easy Dotnet')
    assert(vim.b.easy_dotnet_bootstrap_namespace_pending, name .. ' missed namespace bootstrapping')
  end
end
]=],
      root,
      dotnet_dir,
      kind,
      tostring(startup == true)
    )
    child.run({
      init = init,
      files = startup and { kind == 'unrelated' and 'notes.txt' or 'First.cs' },
    })
  end

  it('registers namespace bootstrapping before reading the first C# file', function()
    check_bootstrap('existing')
  end)

  it('registers namespace bootstrapping before creating the first C# file', function()
    check_bootstrap('new')
  end)

  it('bootstraps an existing C# file passed on the command line', function()
    check_bootstrap('existing', true)
  end)

  it('bootstraps a new C# file passed on the command line', function()
    check_bootstrap('new', true)
  end)

  it('keeps Easy Dotnet lazy for unrelated startup files', function()
    check_bootstrap('unrelated', true)
  end)
end)
