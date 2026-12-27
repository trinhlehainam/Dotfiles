-- https://github.com/folke/snacks.nvim
-- Snacks.nvim is a collection of small QoL plugins for Neovim
return {
  'folke/snacks.nvim',
  priority = 1000,
  lazy = false,
  ---@type snacks.Config
  opts = {
    -- ╭─────────────────────────────────────────────────────────╮
    -- │                     Picker Module                       │
    -- ╰─────────────────────────────────────────────────────────╯
    --- @doc: https://github.com/folke/snacks.nvim/blob/main/docs/picker.md#%EF%B8%8F-config
    --- @type snacks.picker.Config
    picker = {
      enabled = true,
      -- Replace vim.ui.select with snacks picker
      ui_select = true,

      -- Matcher configuration
      matcher = {
        frecency = true, -- enable frecency sorting (built-in, no extension needed)
        history_bonus = true, -- boost recently used items
      },

      -- Source-specific configurations
      sources = {
        --- @doc: https://github.com/folke/snacks.nvim/blob/main/docs/picker.md#files
        files = {
          hidden = true, -- show hidden/dot files
          exclude = { '.git' }, -- exclude .git directory
        },
        --- @doc: https://github.com/folke/snacks.nvim/blob/main/docs/picker.md#grep
        grep = {
          hidden = true, -- search in hidden files
          exclude = { '.git' }, -- exclude .git directory
        },
      },

      -- Icons (requires nerd font)
      icons = {
        files = {
          enabled = vim.g.have_nerd_font,
        },
      },
    },

    -- ╭─────────────────────────────────────────────────────────╮
    -- │                    Other Modules                        │
    -- ╰─────────────────────────────────────────────────────────╯
    -- Enable other useful snacks modules
    bigfile = { enabled = true },
    -- Noice sends notifications here.
    notifier = {
      enabled = true,
      timeout = 5000,
      padding = false, -- It would cut off the end of wrapped messages.
      -- The popup's height comes from the length of each line. An empty line would count as none,
      -- and a wide character that does not fit leaves a cell free. Spaces make up for both.
      style = function(buf, notif, ctx)
        ctx.notifier:get_render('compact')(buf, notif, ctx)
        for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
          local cells = vim.fn.strdisplaywidth(line)
          local is_wide = cells > vim.fn.strchars(line)
          local spaces = line == '' and 1 or is_wide and math.floor(cells / 40) or 0
          vim.api.nvim_buf_set_lines(buf, i - 1, i, false, { line .. (' '):rep(spaces) })
        end
      end,
    },
    quickfile = { enabled = true },
    terminal = { enabled = true },
    image = { enabled = true },
    styles = {
      -- Show long messages in full, and keep brackets that Markdown would hide.
      notification = { wo = { wrap = true, conceallevel = 0 } },
    },
  },
  config = function(_, opts)
    local notify = vim.notify
    require('snacks').setup(opts)
    -- The notifier takes over vim.notify at once. Leave that to Noice, so that messages
    -- from startup stay in :messages and in the Noice history.
    vim.notify = notify
  end,

  -- ╭─────────────────────────────────────────────────────────╮
  -- │                       Keymaps                           │
  -- ╰─────────────────────────────────────────────────────────╯
  keys = {
    -- ── File/Buffer Pickers ──────────────────────────────────
    {
      '<leader><leader>',
      function()
        Snacks.picker.buffers()
      end,
      desc = '[ ] Find existing buffers',
    },
    {
      '<leader>sf',
      function()
        Snacks.picker.files()
      end,
      desc = '[S]earch [F]iles',
    },
    {
      '<leader>s.',
      function()
        Snacks.picker.recent()
      end,
      desc = '[S]earch Recent Files ("." for repeat)',
    },
    {
      '<leader>sn',
      function()
        Snacks.picker.files({ cwd = vim.fn.stdpath('config') })
      end,
      desc = '[S]earch [N]eovim files',
    },

    -- ── Grep/Search Pickers ──────────────────────────────────
    {
      '<leader>sg',
      function()
        Snacks.picker.grep()
      end,
      desc = '[S]earch by [G]rep',
    },
    {
      '<leader>sw',
      function()
        Snacks.picker.grep_word()
      end,
      desc = '[S]earch current [W]ord',
    },
    {
      '<leader>/',
      function()
        Snacks.picker.lines({ layout = 'dropdown' })
      end,
      desc = '[/] Fuzzily search in current buffer',
    },
    {
      '<leader>s/',
      function()
        Snacks.picker.grep_buffers()
      end,
      desc = '[S]earch [/] in Open Files',
    },

    -- ── Vim/Neovim Pickers ───────────────────────────────────
    {
      '<leader>sh',
      function()
        Snacks.picker.help()
      end,
      desc = '[S]earch [H]elp',
    },
    {
      '<leader>sk',
      function()
        Snacks.picker.keymaps()
      end,
      desc = '[S]earch [K]eymaps',
    },
    {
      '<leader>sc',
      function()
        Snacks.picker.colorschemes()
      end,
      desc = '[S]earch [C]olorscheme',
    },
    {
      '<leader>ss',
      function()
        Snacks.picker.pickers()
      end,
      desc = '[S]earch [S]elect Snacks pickers',
    },
    {
      '<leader>sd',
      function()
        Snacks.picker.diagnostics()
      end,
      desc = '[S]earch [D]iagnostics',
    },
    {
      '<leader>sr',
      function()
        Snacks.picker.resume()
      end,
      desc = '[S]earch [R]esume',
    },

    -- ── Git Pickers ──────────────────────────────────────────
    {
      '<leader>gb',
      function()
        Snacks.picker.git_branches()
      end,
      desc = '[G]it [B]ranches',
    },
    {
      '<leader>gl',
      function()
        Snacks.picker.git_log()
      end,
      desc = '[G]it [L]og',
    },
    {
      '<leader>gf',
      function()
        Snacks.picker.git_log_file()
      end,
      desc = '[G]it Log [F]ile',
    },

    -- ── Terminal ──────────────────────────────────────────
    {
      '<c-\\>',
      function()
        Snacks.terminal()
      end,
      mode = { 'n', 't' },
      desc = 'Toggle Terminal',
    },
    {
      '<c-¥>',
      function()
        Snacks.terminal()
      end,
      mode = { 'n', 't' },
      desc = 'Toggle Terminal (JP keyboard)',
    },
  },

  init = function()
    if vim.fn.has('win32') == 1 then
      -- Use PowerShell on Windows with UTF-8 input and output.
      -- Ref: https://github.com/akinsho/toggleterm.nvim/wiki/Tips-and-Tricks#using-toggleterm-with-powershell
      local powershell_options = {
        shell = vim.fn.executable('pwsh') == 1 and 'pwsh' or 'powershell',
        shellcmdflag = '-NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command [Console]::InputEncoding=[Console]::OutputEncoding=[System.Text.Encoding]::UTF8;',
        shellredir = '-RedirectStandardOutput %s -NoNewWindow -Wait',
        shellpipe = '2>&1 | Out-File -Encoding UTF8 %s; exit $LastExitCode',
        shellquote = '',
        shellxquote = '',
      }

      for option, value in pairs(powershell_options) do
        vim.o[option] = value
      end
    end
  end,
}
