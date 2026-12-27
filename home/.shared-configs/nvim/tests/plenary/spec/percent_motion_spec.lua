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
