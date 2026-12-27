local lspconfig = vim.env.LSPCONFIG_DIR or (vim.fn.stdpath('data') .. '/lazy/nvim-lspconfig')

describe('Tailwind file watching', function()
  local has, executable, runtimepath = vim.fn.has, vim.fn.executable, vim.o.runtimepath

  before_each(function()
    vim.opt.runtimepath:append(lspconfig)
  end)

  after_each(function()
    vim.fn.has, vim.fn.executable, vim.o.runtimepath = has, executable, runtimepath
  end)

  for _, case in ipairs({
    { system = 'linux', inotifywait = 0, editor = false },
    { system = 'linux', inotifywait = 1, editor = true },
    { system = 'mac', inotifywait = 0, editor = true },
    { system = 'win32', inotifywait = 0, editor = true },
  }) do
    local name = ('is done by the %s on %s with inotifywait=%d'):format(
      case.editor and 'editor' or 'server',
      case.system,
      case.inotifywait
    )
    it(name, function()
      vim.fn.has = function(feature)
        if feature == 'linux' or feature == 'mac' or feature == 'win32' then
          return feature == case.system and 1 or 0
        end
        return has(feature)
      end
      vim.fn.executable = function(command)
        return command == 'inotifywait' and case.inotifywait or executable(command)
      end
      local language =
        dofile(vim.g.project_settings_test_repo_root .. '/lua/configs/lsp/tailwindcss.lua')
      local config = vim.tbl_deep_extend(
        'force',
        dofile(lspconfig .. '/lsp/tailwindcss.lua'),
        language.servers.tailwindcss
      )
      assert.equals(
        case.editor,
        config.capabilities.workspace.didChangeWatchedFiles.dynamicRegistration
      )
    end)
  end
end)
