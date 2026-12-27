local lspconfig = vim.env.LSPCONFIG_DIR or (vim.fn.stdpath('data') .. '/lazy/nvim-lspconfig')

describe('Tailwind file watching', function()
  local has, runtimepath = vim.fn.has, vim.o.runtimepath

  before_each(function()
    vim.opt.runtimepath:append(lspconfig)
  end)

  after_each(function()
    vim.fn.has, vim.o.runtimepath = has, runtimepath
  end)

  for system, editor_watches in pairs({ linux = false, mac = true, win32 = true }) do
    it(
      (editor_watches and 'stays with' or 'moves out of') .. ' the editor on ' .. system,
      function()
        vim.fn.has = function(feature)
          if feature == 'linux' or feature == 'mac' or feature == 'win32' then
            return feature == system and 1 or 0
          end
          return has(feature)
        end
        local language =
          dofile(vim.g.project_settings_test_repo_root .. '/lua/configs/lsp/tailwindcss.lua')
        local config = vim.tbl_deep_extend(
          'force',
          dofile(lspconfig .. '/lsp/tailwindcss.lua'),
          language.servers.tailwindcss
        )
        assert.equals(
          editor_watches,
          config.capabilities.workspace.didChangeWatchedFiles.dynamicRegistration
        )
      end
    )
  end
end)
