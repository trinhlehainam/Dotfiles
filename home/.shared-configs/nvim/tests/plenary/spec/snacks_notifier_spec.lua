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
    return table.concat(api.nvim_buf_get_lines(notif.win.buf, 0, -1, false))
  end

  it('keeps the last wide glyph in a 31-cell notification', function()
    local message = ('日'):rep(76)
    assert.equals(message, check_width(78, message, 6))
  end)

  it('fits indented messages even when the editor repeats indentation on wrapped rows', function()
    vim.o.wrap, vim.o.breakindent = false, true
    check_width(80, '      ' .. ('日'):rep(43), 3)
  end)

  it('counts tabs from the start of the line across soft wraps', function()
    vim.o.wrap, vim.o.tabstop = false, 2
    local message = ('a\t語'):rep(21)
    assert.equals(message, check_width(54, message, 5))
  end)

  it('adds no empty row when a wide line fits exactly', function()
    check_width(130, ('日'):rep(52), 2)
  end)

  it('counts empty lines between and after text', function()
    check_width(78, 'one\n\nthree\n', 4)
  end)
end)
