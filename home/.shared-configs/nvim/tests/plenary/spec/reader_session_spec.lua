local child = require('child_nvim')

local function run_reader(session_first)
  local root = vim.g.project_settings_test_repo_root
  local plugins = vim.fn.stdpath('data') .. '/lazy'
  local auto_session_dir = vim.env.AUTO_SESSION_DIR or (plugins .. '/auto-session')
  local reader_dir = vim.env.MARKDOWN_TABLE_WRAP_DIR or (plugins .. '/markdown-table-wrap.nvim')
  child.run({
    init = ('local root, auto_session_dir, reader_dir, session_first = %q, %q, %q, %s\n'):format(
      root,
      auto_session_dir,
      reader_dir,
      tostring(session_first)
    )
      .. [=[
local temp = vim.env.NVIM_TEST_ROOT
local source = temp .. '/source.md'
local session = temp .. '/session.vim'
local contents = { '# Reader session test' }
vim.fn.writefile(contents, source)

if session_first then
  vim.o.swapfile = true
  vim.o.directory = temp .. '/swap//'
  vim.opt.sessionoptions = { 'blank', 'buffers', 'curdir', 'tabpages' }
  vim.fn.mkdir(temp .. '/swap', 'p')
  vim.cmd.edit(source)
  local source_buf = vim.api.nvim_get_current_buf()
  local placeholder = vim.api.nvim_create_buf(false, true)
  vim.bo[placeholder].buftype = 'acwrite'
  vim.api.nvim_buf_set_name(placeholder, 'markdown-table-wrap://reader/v1/98/' .. vim.uri_encode(source))
  vim.api.nvim_set_current_buf(placeholder)
  vim.cmd.mksession({ session, bang = true })
  vim.api.nvim_buf_delete(placeholder, { force = true })
  vim.api.nvim_buf_delete(source_buf, { force = true })
end

local auto_session = dofile(root .. '/lua/plugins/auto-session.lua')
auto_session.dir = auto_session_dir
auto_session.opts = {
  auto_restore = false,
  auto_save = false,
  root_dir = temp .. '/sessions',
  session_lens = { load_on_setup = false, session_control = { control_dir = temp .. '/control' } },
}
local reader_spec = dofile(root .. '/lua/plugins/markdown-table-wrap.lua')
reader_spec.dir = reader_dir
local options = dofile(vim.env.NVIM_TEST_RUNNER).lazy_options()
options.pkg = { enabled = false }
require('lazy').setup({ auto_session, reader_spec }, options)

local source_buf, view
local writes = 0
local flag_only = vim.fn.exists('##BufModifiedSet') == 0

function _G.nvim_test_check()
  local plugin = require('lazy.core.config').plugins['markdown-table-wrap.nvim']
  assert(not plugin._.loaded, 'Reader must stay lazy before Markdown or session restore')
  if session_first then
    assert(require('auto-session').restore_session_file(session, { show_message = false }))
    assert(plugin._.loaded, 'SessionLoadPre must load Reader without a Markdown startup file')
    assert(vim.wait(1000, function()
      return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) == vim.fs.normalize(source)
    end), 'Reader placeholder must resolve to its source file')
    assert(vim.bo.swapfile, 'Recovered source must retain swap protection')
    assert(vim.deep_equal(contents, vim.api.nvim_buf_get_lines(0, 0, -1, false)))
  else
    vim.cmd.edit(source)
    assert(plugin._.loaded, 'opening Markdown must load Reader')
  end

  source_buf = vim.fn.bufnr(source)
  vim.cmd('MarkdownTableReader')
  view = vim.api.nvim_get_current_buf()
  local reader = require('markdown-table-wrap.reader')
  assert(reader.is_reader(view) and reader.source_bufnr(view) == source_buf)
  vim.api.nvim_create_autocmd('BufWritePost', {
    buffer = source_buf,
    callback = function() writes = writes + 1 end,
  })
  if flag_only then
    vim.bo[source_buf].modified = true
  else
    vim.api.nvim_buf_set_lines(source_buf, -1, -1, false, { 'hidden edit' })
  end
end

function _G.nvim_test_after_drain()
  if flag_only then
    assert(vim.bo[view].modified, 'a flag-only modified change must reach Reader')
  else
    assert(vim.bo[view].modified, 'a hidden Source edit must mark Reader modified')
  end
  -- Write the hidden Source first so an out-of-date Reader would write it again.
  vim.cmd('silent wall')
  assert(not vim.bo[view].modified and not vim.bo[source_buf].modified, 'Reader must be clean after the Source write')
  assert(writes == 1, ('Source must be written once, got %d'):format(writes))
end
]=],
  })
end

describe('Reader activation', function()
  it('lazy-loads when opening Markdown and mirrors the Source modified state', function()
    run_reader(false)
  end)

  it('lazy-loads recovery hooks and restores the source with swap protection', function()
    run_reader(true)
  end)
end)
