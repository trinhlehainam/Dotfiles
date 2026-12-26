return {
  'mrjones2014/codesettings.nvim',
  lazy = false,
  opts = function()
    return {
      config_file_paths = { '.vscode/settings.json' },
      live_reload = false,
      jsonls_integration = true,
      -- lazydev loads these annotations only in projects that use them.
      lua_ls_integration = false,
      root_dir = require('configs.project.vscode_settings').root_dir,
    }
  end,
}
