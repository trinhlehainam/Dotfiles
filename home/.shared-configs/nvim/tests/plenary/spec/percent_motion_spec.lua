describe('% with Tree-sitter highlighting', function()
  local function press(keys, filetype, lines, from)
    vim.cmd('enew!')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.filetype = filetype
    vim.treesitter.start(0, filetype)
    vim.api.nvim_win_set_cursor(0, from)
    vim.api.nvim_feedkeys(keys, 'mtx', false)
    return vim.api.nvim_win_get_cursor(0)
  end

  before_each(function()
    -- Only the % mappings are under test, so the textobject plugin can be a stub.
    local stub = setmetatable({}, {
      __index = function()
        return function() end
      end,
    })
    for _, name in ipairs({ '', '.select', '.swap', '.move', '.repeatable_move' }) do
      package.loaded['nvim-treesitter-textobjects' .. name] = stub
    end
    vim.g.no_plugin_maps = true -- As in plugins/nvim-treesitter.lua.
    vim.o.packpath = vim.env.VIMRUNTIME
    vim.cmd('runtime plugin/matchit.vim')
    vim.cmd('filetype plugin on')
    require('configs.plugins.nvim-treesitter-textobjects')
  end)

  it('jumps between keywords', function()
    assert.same({ 3, 0 }, press('%', 'lua', { 'if x then', '  y()', 'end' }, { 1, 0 }))
  end)

  it('finishes a manual Ctrl-O motion before Insert mode resumes', function()
    local keys = vim.api.nvim_replace_termcodes('i<C-o>%X<Esc>', true, false, true)
    press(keys, 'lua', { 'text(some)' }, { 1, 2 })
    assert.equals('text(someX)', vim.api.nvim_get_current_line())
    press(keys, 'lua', { 'plain' }, { 1, 2 })
    assert.equals('plXain', vim.api.nvim_get_current_line())
  end)

  it('honors a count for a manual Ctrl-O percent motion', function()
    local keys = vim.api.nvim_replace_termcodes('i<C-o>50%X<Esc>', true, false, true)
    press(keys, 'lua', { 'a', 'b', 'c', 'd' }, { 1, 0 })
    assert.same({ 'a', 'Xb', 'c', 'd' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('keeps Insert mode and lands just inside the delimiter with Ctrl-E', function()
    require('configs.keymaps')
    for _, case in ipairs({
      { 'te|xt(some)', 'text(Xsome)' },
      { 'text|(some)', 'text(Xsome)' },
      { 'text(|some)', 'text(Xsome)' },
      { '|(some)', '(Xsome)' },
      { '(|)', '(X)' },
      { '日本(|語)', '日本(X語)' },
      { 'text(some)|', 'text(some)X' },
      { 'plain|', 'plainX' },
      { '|plain', 'Xplain' },
    }) do
      local before, after = case[1]:match('^(.-)|(.*)$')
      local insert = after == '' and 'A' or 'i'
      local keys = vim.api.nvim_replace_termcodes(insert .. '<C-e>X<Esc>', true, false, true)
      press(keys, 'lua', { before .. after }, { 1, #before })
      assert.equals(case[2], vim.api.nvim_get_current_line(), case[1])
    end
  end)

  it('skips quoted brackets that matchit would stop at', function()
    assert.same({ 1, 17 }, press('%', 'vim', { "let d = {'a': '}'}" }, { 1, 8 }))
    assert.same({ 1, 14 }, press('%', 'markdown', { '(see ":)" here)' }, { 1, 0 }))
  end)

  it('stops :normal and macros at a line without a match', function()
    press('%', 'lua', { 'f(a) b', 'keep this line', 'g(c) d' }, { 1, 0 })
    vim.cmd('%normal %D')
    assert.same({ 'f(a', 'keep this line', 'g(c' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('changes nothing after an operator when there is no match', function()
    press('d%', 'lua', { 'local x = 1' }, { 1, 6 })
    assert.same({ 'local x = 1' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)
end)
