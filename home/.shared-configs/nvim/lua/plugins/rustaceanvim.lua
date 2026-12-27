return {
  -- https://github.com/mrcjkb/rustaceanvim
  'mrcjkb/rustaceanvim',
  dependencies = {
    'neovim/nvim-lspconfig',
  },
  version = '^9',
  lazy = false, -- This plugin is already lazy
  init = function()
    local workspace = require('features.rust_workspace')
    -- Since version 8 the plugin no longer reads .vscode/settings.json. rust-analyzer needs it at
    -- launch, for example for server.path, and again on :RustAnalyzer reloadSettings.
    local function settings(root, default_settings)
      local merged = require('configs.project.vscode_settings').start_settings(
        workspace.settings_dir(root),
        'rust-analyzer',
        require('rustaceanvim.config.server').load_rust_analyzer_settings(
          root,
          { default_settings = default_settings }
        )
      )
      -- The plugin adds this argument for its clippy default. cargo check fails on it.
      local check = vim.tbl_get(merged, 'rust-analyzer', 'check')
      if
        type(check) == 'table'
        and check.command ~= 'clippy'
        and vim.deep_equal(check.extraArgs, { '--no-deps' })
      then
        check.extraArgs = nil
      end
      return merged
    end

    -- Keep Rust test commands using Neotest even before its first lazy load.
    vim.g.rustaceanvim = {
      tools = { test_executor = 'neotest' },
      server = {
        -- The language installer starts this plugin after rust-analyzer is ready.
        auto_attach = false,
        -- Older locks (before v8) also search above the repository for server.path.
        -- Use only our bounded lookup while upgrading.
        load_vscode_settings = false,
        root_dir = workspace.root_dir,
        settings = settings,
        -- :RustAnalyzer restart and target reuse the old config, so read the project file again.
        -- Keep the two values the plugin sets itself, which are the ones that did not come from
        -- the file last time. A changed server.path still needs :RustAnalyzer stop and start.
        before_init = function(params, config)
          -- This table also gets the projects opened later. A restart must not forget them.
          local folders = params.workspaceFolders ~= vim.NIL and params.workspaceFolders or nil
          config.workspace_folders = folders
          local old = config.settings['rust-analyzer'] or {}
          local new = settings(config.root_dir, config.default_settings)['rust-analyzer']
          local from_file = config.project_settings or new
          config.project_settings = vim.deepcopy(new)
          for _, key in ipairs({ { 'files', 'watcher' }, { 'cargo', 'target' } }) do
            local value = vim.tbl_get(old, unpack(key))
            if value and value ~= vim.tbl_get(from_file, unpack(key)) then
              new = vim.tbl_deep_extend('force', new, { [key[1]] = { [key[2]] = value } })
            end
          end
          config.settings['rust-analyzer'] = new
          -- A file opened outside any project. Next to projects, it would keep them from loading.
          local detached = vim.tbl_get(config, 'init_options', 'detachedFiles')
          if folders and #folders > 1 then
            detached = nil
          end
          params.initializationOptions = vim.tbl_extend('force', new, { detachedFiles = detached })
        end,
      },
      -- Keep the adapter discoverable before first installation; DAP waits for Mason.
      dap = {
        adapter = {
          type = 'server',
          port = '${port}',
          executable = {
            command = vim.fs.joinpath(
              vim.fn.stdpath('data'),
              'mason',
              'packages',
              'codelldb',
              'extension',
              'adapter',
              'codelldb' .. (require('utils.common').IS_WINDOWS and '.exe' or '')
            ),
            args = { '--port', '${port}' },
            detached = not require('utils.common').IS_WINDOWS,
          },
        },
      },
    }
  end,
}
