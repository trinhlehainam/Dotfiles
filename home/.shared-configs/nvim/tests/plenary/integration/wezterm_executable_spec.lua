describe('WezTerm executable lookup', function()
  local home = vim.fn.fnamemodify(vim.g.project_settings_test_repo_root, ':h:h')
  local function lookup(path, readable, fallback, global)
    local probes, calls = {}, {}
    local wezterm = {
      GLOBAL = global or {},
      run_child_process = function(args)
        table.insert(calls, args)
        return fallback
      end,
    }
    local chunk = assert(loadfile(home .. '/dot_config/wezterm/utils/executable.lua'))
    -- Keep the fake filesystem and Windows environment local to this module.
    setfenv(
      chunk,
      setmetatable({
        require = function(name)
          return name == 'wezterm' and wezterm or { is_win = true }
        end,
        os = {
          getenv = function(key)
            return ({ PATH = path, SystemDrive = 'C:' })[key]
          end,
        },
        io = {
          open = function(file)
            table.insert(probes, file)
            if file == readable then
              return { close = function() end }
            end
            return nil, 'not found', 2
          end,
        },
      }, { __index = _G })
    )
    return chunk(), probes, calls
  end

  it('finds a local shell after a network path without starting where.exe', function()
    local command = [[c:\Program Files\Pwsh\pwsh.exe]]
    local executable, probes, calls =
      lookup([[\\host\apps;D:\apps;c:\Program Files\Pwsh]], command, false)
    assert.is_true(executable.exists('pwsh.exe'))
    assert.is_true(executable.exists('pwsh.exe'))
    assert.same({ command }, probes)
    assert.same({}, calls)
  end)

  it('asks where.exe about aliases and paths that cannot be checked directly', function()
    local executable, _, calls = lookup([[C:\WindowsApps]], nil, true)
    assert.is_true(executable.exists('wsl.exe'))
    assert.same({ { 'where.exe', '/Q', 'wsl.exe' } }, calls)
    local quoted, probes, requests = lookup([["C:\path;with;semicolons"]], nil, false)
    assert.is_false(quoted.exists('cmd.exe'))
    assert.same({}, probes)
    assert.equals(1, #requests)
  end)

  it('rechecks a previously missing executable after config reload', function()
    local shared = {}
    local missing = lookup([[C:\bin]], nil, false, shared)
    assert.is_false(missing.exists('pwsh.exe'))
    local installed, _, calls = lookup([[C:\bin]], nil, true, shared)
    assert.is_true(installed.exists('pwsh.exe'))
    assert.equals(1, #calls)
  end)
end)
