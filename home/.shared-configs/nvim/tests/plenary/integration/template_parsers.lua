-- Exercise real nested injections. An installed grammar alone is not proof that
-- the first open buffer highlights the embedded languages.
assert(vim.env.XDG_DATA_HOME:find('nvim%-tool%-install%-'), 'Use the isolated test runner')
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local plugin = vim.fs.joinpath(vim.env.NVIM_TEST_PLUGIN_DIR, 'nvim-treesitter')
assert(vim.fn.isdirectory(plugin) == 1, 'Missing plugin checkout: ' .. plugin)
vim.opt.runtimepath:append(plugin)
vim.opt.swapfile = false
vim.opt.undofile = false
vim.cmd('filetype on')
require('configs.filetypes')
package.loaded['configs.plugins.noice'] = { parsers = {} }
require('configs.plugins.nvim-treesitter')

vim.fn.mkdir(vim.env.XDG_DATA_HOME, 'p')

local function check(filename, language, example, embedded)
  local path = vim.fs.joinpath(vim.env.XDG_DATA_HOME, filename)
  vim.fn.writefile({
    '<section>',
    example,
    '<script>const active = true;</script>',
    '<style>span { color: red; }</style>',
    '</section>',
  }, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  assert(vim.bo[buf].filetype == language, 'Unexpected filetype for ' .. filename)
  assert(
    vim.wait(100000, function()
      return vim.treesitter.highlighter.active[buf] ~= nil
    end, 50),
    'No highlighter for ' .. filename
  )

  local tree = assert(vim.treesitter.get_parser(buf, language))
  tree:parse(true)
  local function highlighted(row, word, lang)
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    local col = assert(line:find(word, 1, true)) - 1
    local captures = vim.treesitter.get_captures_at_pos(buf, row - 1, col)
    assert(
      vim.iter(captures):any(function(capture)
        return capture.lang == lang
      end),
      ('%s missing at %s in %s'):format(lang, word, filename)
    )
  end

  highlighted(1, 'section', language == 'razor' and 'html' or 'blade')
  highlighted(2, 'user', embedded)
  highlighted(3, 'active', 'javascript')
  highlighted(4, 'color', 'css')
  assert(buf == vim.api.nvim_get_current_buf() and tick == vim.api.nvim_buf_get_changedtick(buf))
  print('PASS first-buffer highlighting in ' .. filename)
end

check('View.blade.php', 'blade', '<span>{{ $user }}</span>', 'php_only')
check('View.razor', 'razor', '<span>@user</span>', 'razor')
