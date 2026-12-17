local child = require('child_nvim')

describe('Markdown tables', function()
  it('wraps long cells on screen and saves an edited row as one source line', function()
    local root = vim.g.project_settings_test_repo_root
    local renderer = vim.env.RENDER_MARKDOWN_DIR
      or (vim.fn.stdpath('data') .. '/lazy/render-markdown.nvim')
    child.run({
      init = ('local root, renderer = %q, %q\n'):format(root, renderer)
        .. [=[
local spec = dofile(root .. '/lua/plugins/render-markdown.lua')
spec.dir = renderer
spec.dependencies = nil
require('lazy').setup({ spec }, dofile(vim.env.NVIM_TEST_RUNNER).lazy_options())

function _G.nvim_test_check()
  vim.o.columns = 50
  local notes = ('a long cell '):rep(8) .. '最後'
  local contents = { 'Intro', '', '| Name | Notes |', '| --- | --- |', '| A | ' .. notes .. ' |', '', 'End' }
  vim.fn.writefile(contents, 'table.md')
  vim.cmd.edit('table.md')

  -- A wrapped continuation keeps the first column empty and the last cell inside the border.
  assert(vim.wait(2000, function()
    vim.cmd.redraw()
    for row = 1, vim.o.lines do
      local line = {}
      for col = 1, vim.o.columns do
        line[col] = vim.fn.screenstring(row, col)
      end
      if table.concat(line):match('│%s+│.-最後%s*│') then
        return true
      end
    end
  end, 50), 'expected a wrapped table cell')

  assert(vim.bo.buftype == '' and not vim.bo.modified)
  vim.api.nvim_buf_set_text(0, 4, 2, 4, 3, { 'Edited' })
  vim.cmd.write()
  contents[5] = '| Edited | ' .. notes .. ' |'
  assert(vim.deep_equal(contents, vim.fn.readfile('table.md')))
end
]=],
    })
  end)
end)
