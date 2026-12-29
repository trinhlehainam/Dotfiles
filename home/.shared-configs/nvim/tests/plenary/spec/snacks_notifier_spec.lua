-- Measure the actual float. Counting characters misses the spare cell when
-- a wide glyph would straddle the right edge of the notification.
describe('Snacks notifications', function()
  local api = vim.api
  local columns = vim.o.columns
  local wrap, breakindent, tabstop = vim.o.wrap, vim.o.breakindent, vim.o.tabstop
  local plugin = vim.env.SNACKS_DIR or (vim.fn.stdpath('data') .. '/lazy/snacks.nvim')
  assert(vim.fn.isdirectory(plugin) == 1, 'snacks.nvim missing; set SNACKS_DIR')
  vim.opt.runtimepath:append(vim.fs.abspath(plugin))
  local spec = require('plugins.snacks')
  spec.config(nil, { notifier = spec.opts.notifier, styles = spec.opts.styles })
  local notifier = require('snacks').notifier

  after_each(function()
    notifier.hide()
    vim.o.columns = columns
    vim.o.wrap, vim.o.breakindent, vim.o.tabstop = wrap, breakindent, tabstop
  end)

  local function check_width(cols, message, rows)
    vim.o.columns = cols
    local id = notifier.notify(message, 'info', { timeout = 0 })
    local notif = notifier.get_history({
      filter = function(item)
        return item.id == id
      end,
    })[1]
    assert.is_true(vim.wait(2000, function()
      return notif.win and notif.win:win_valid()
    end, 10))
    local win = notif.win.win
    assert.equals(rows, api.nvim_win_text_height(win, {}).all)
    assert.equals(rows, api.nvim_win_get_height(win))
    assert.equals(message, notif.msg)
    return win, api.nvim_buf_get_lines(notif.win.buf, 0, -1, false)
  end

  it('keeps the last wide glyph in a 31-cell notification', function()
    local message = ('日'):rep(76)
    local _, lines = check_width(78, message, 6)
    assert.equals(message, table.concat(lines))
  end)

  it('fits indented messages even when the editor repeats indentation on wrapped rows', function()
    vim.o.wrap, vim.o.breakindent = false, true
    check_width(80, '      ' .. ('日'):rep(43), 3)
  end)

  -- A hard break can move the next tab stop without changing the row count.
  -- Compare X's position with native wrapping at the same window width.
  local function check_marker(cols, message, rows, column)
    vim.o.wrap = false
    local win, lines = check_width(cols, message .. 'X', rows)
    vim.cmd('redraw!')
    local first = vim.fn.screenpos(win, 1, 1)
    local marker = vim.fn.screenpos(win, #lines, #lines[#lines])
    assert.equals(rows - 1, marker.row - first.row)
    assert.equals(column, marker.col - first.col + 1)
    return win
  end

  it('counts tabs from the start of the line across soft wraps', function()
    vim.o.tabstop = 2
    check_marker(54, ('a\t語'):rep(21), 5, 3)
  end)

  it('preserves the tab stop after a wide glyph wraps at column 31', function()
    vim.o.tabstop = 8
    check_marker(78, ('日'):rep(16) .. '\t', 2, 10)
  end)

  it('uses the popup tab width when the sending buffer overrides it', function()
    vim.o.tabstop = 2
    vim.bo.tabstop = 8
    check_marker(78, 'a\tb\tc\t' .. ('日'):rep(24), 2, 25)
  end)

  it('keeps the tabbed popup at 41 cells when 40 cells precede a wide glyph', function()
    vim.o.tabstop = 8
    local win = check_marker(103, ('語'):rep(25) .. '\tab\t', 2, 24)
    assert.equals(41, api.nvim_win_get_width(win))
  end)

  it('adds no empty row when a wide line fits exactly', function()
    check_width(130, ('日'):rep(52), 2)
  end)

  it('counts empty lines between and after text', function()
    check_width(78, 'one\n\nthree\n', 4)
  end)
end)
