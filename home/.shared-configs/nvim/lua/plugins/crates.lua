return {
  'saecki/crates.nvim',
  -- v0.7.1 cannot read crates.io replies after 2027-02-01. Return to a tag once v0.8.0 is out.
  branch = 'main',
  -- setup() attaches the current manifest. Load after the read/new-file events
  -- so Lazy cannot replay those events and attach the first buffer twice.
  event = 'BufEnter Cargo.toml',
  config = function()
    -- Stable configuration documentation
    -- INFO: https://github.com/saecki/crates.nvim/wiki

    local crates = require('crates')
    crates.setup({
      lsp = {
        enabled = true,
        on_attach = function(_, bufnr)
          local function map(mode, lhs, rhs, desc)
            vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = desc })
          end
          map('n', '<leader>ct', crates.toggle, '[C]rates [T]oggle')
          map('n', '<leader>cr', crates.reload, '[C]rates [R]eload')
          map('n', '<leader>cv', crates.show_versions_popup, '[C]rates [V]ersions')
          map('n', '<leader>cf', crates.show_features_popup, '[C]rates [F]eatures')
          map('n', '<leader>cd', crates.show_dependencies_popup, '[C]rates [D]ependencies')
          map('n', '<leader>cu', crates.update_crate, '[C]rates [U]pdate')
          map('v', '<leader>cu', crates.update_crates, '[C]rates [U]pdate')
          map('n', '<leader>ca', crates.update_all_crates, '[C]rates Update [A]ll')
          map('n', '<leader>cU', crates.upgrade_crate, '[C]rates [U]pgrade')
          map('v', '<leader>cU', crates.upgrade_crates, '[C]rates [U]pgrade')
          map('n', '<leader>cA', crates.upgrade_all_crates, '[C]rates Upgrade [A]ll')
          map('n', '<leader>cH', crates.open_homepage, '[C]rates Open [H]omepage')
          map('n', '<leader>cR', crates.open_repository, '[C]rates Open [R]epository')
          map('n', '<leader>cD', crates.open_documentation, '[C]rates Open [D]ocumentation')
          map('n', '<leader>cC', crates.open_crates_io, '[C]rates Open [C]rates')
        end,
        actions = true,
        completion = true,
        hover = true,
      },
    })

    -- For later manifests the plugin handles BufRead only. Forward new files too.
    vim.api.nvim_create_autocmd('BufNewFile', {
      group = 'Crates',
      pattern = 'Cargo.toml',
      callback = function(args)
        vim.api.nvim_exec_autocmds('BufRead', { group = 'Crates', buffer = args.buf })
      end,
    })
  end,
}
