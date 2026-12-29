-- https://github.com/folke/snacks.nvim
-- Snacks.nvim is a collection of small QoL plugins for Neovim

-- Snacks sizes wrapped rows by dividing the line's display width by the
-- window width. Neovim leaves a cell unused when a wide glyph won't fit.
-- Account for that cell in the popup, keeping history untouched.
local function notification_line(line, width, tabstop)
  if line == '' then
    return ' ' -- An empty line would count as zero rows.
  end
  local tabs = line:find('\t', 1, true)
  if not tabs and (not line:find('[\128-\255]') or vim.fn.strdisplaywidth(line) <= width) then
    return line
  end
  local chars = vim.fn.split(line, [[\zs]])
  local col = 0
  for i, char in ipairs(chars) do
    local cells = vim.api.nvim_strwidth(char)
    if char == '\t' then
      -- Snacks measures in the sending buffer, which can have different tab
      -- stops. Expand at the popup's current display column.
      cells = tabstop - col % tabstop
      chars[i] = (' '):rep(cells)
    elseif cells == 2 and col % width == width - 1 then
      -- A hard break can shrink the popup by one column. Fill the spare
      -- cell instead when tab alignment depends on keeping the full width.
      chars[i] = (tabs and ' ' or '\n') .. char
      col = col + 1 -- Native wrapping counts the spare cell toward the next tab.
    end
    col = col + cells
  end
  return table.concat(chars)
end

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
        --- @doc: https://github.com/folke/snacks.nvim/blob/main/docs/picker.md#git_branches
        git_branches = {
          -- Snacks puts git.args before the subcommand, but --max-count must
          -- follow "log". The pinned git_log calls cmd synchronously, so wrap
          -- just that call and keep Snacks' own formatting and revision selection.
          preview = function(ctx)
            local previewers = require('snacks.picker.preview')
            local run = previewers.cmd
            previewers.cmd = function(cmd, ...)
              for index, arg in ipairs(cmd) do
                if arg == 'log' then
                  table.insert(cmd, index + 1, '--max-count=200')
                  break
                end
              end
              return run(cmd, ...)
            end
            local ok, err = pcall(previewers.git_log, ctx)
            previewers.cmd = run
            if not ok then
              error(err, 0)
            end
          end,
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
      style = function(buf, notif, ctx)
        -- Only lines longer than the configured maximum can wrap.
        local max = ctx.notifier.opts.width.max
        local width = math.max(1, math.floor(max < 1 and vim.o.columns * max or max))
        local lines = vim.split(notif.msg, '\n', { plain = true })
        local tabstop = vim.bo[buf].tabstop
        for i, line in ipairs(lines) do
          lines[i] = notification_line(line, width, tabstop)
        end
        local display = vim.tbl_extend('force', notif, { msg = table.concat(lines, '\n') })
        ctx.notifier:get_render('compact')(buf, display, ctx)
      end,
    },
    quickfile = { enabled = true },
    terminal = { enabled = true },
    image = { enabled = true },
    styles = {
      -- Repeated indentation would reduce the space available on wrapped rows.
      -- Keep brackets that Markdown would hide.
      notification = { wo = { wrap = true, breakindent = false, conceallevel = 0 } },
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
      desc = '[G]it [B]ranches (preview latest 200 commits)',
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
