local h = require('project_settings_harness')

h.setup()

local join = vim.fs.joinpath
local fs_stat = vim.uv.fs_stat
local fs_statfs = vim.uv.fs_statfs
local notify = vim.notify
local system = vim.system

-- Shell commands with the file as $1 and a prefix for the test's own files as $2. "Gated" ones wait
-- until the test creates the release file.
local GATED = [[
echo run >> "$2.runs"
while [ ! -e "$2.release" ]; do sleep 0.01; done
]]
local STUBS = {
  -- Edits a file in place, like PHP CS Fixer and Pint.
  gated_file = GATED .. 'sed -i.bak s/raw/done/ "$1"; rm -f "$1.bak"',
  -- Reads stdin and writes stdout, like CSharpier and blade-formatter.
  gated_stdin = 'text=$(cat)\n' .. GATED .. 'printf "%s\\n" "$text" | sed s/raw/done/',
  fast = 'echo run >> "$2.runs"; sed s/raw/done/',
  -- Never settles, so a second write that formats again would repeat forever.
  growing = 'echo run >> "$2.runs"; cat; echo x',
  -- Exceeds the usual limit for formatting before the write.
  slow = 'sleep 0.7; sed s/raw/done/',
  failing = 'cat >/dev/null; echo broken >&2; exit 1',
  empty = 'cat >/dev/null',
  -- Prints a complete line and then hangs, as a formatter killed halfway would.
  hanging = 'cat >/dev/null; echo partial; echo run >> "$2.runs"; exec sleep 60',
  quick_file = 'sleep 0.1; sed -i.bak s/raw/done/ "$1"; rm "$1.bak"',
  hanging_file = 'echo $$ >> "$2.pids"; exec sleep 60',
}

local function read(path)
  return table.concat(vim.fn.readfile(path), '\n')
end

local function wait_until(message, predicate, timeout)
  assert(vim.wait(timeout or 5000, predicate, 10), message)
end

describe('format on save', function()
  if vim.fn.has('win32') == 1 then
    pending('formats after the save only on Linux file systems')
    return
  end

  local conform, root, writes, messages, modules, active, processes

  local function config_module(name, value)
    modules[name] = package.loaded[name] or false
    package.loaded[name] = value
  end

  local function load_config(formatters)
    config_module('configs.lsp', { formatters = formatters })
    modules['configs.plugins.conform'] = package.loaded['configs.plugins.conform'] or false
    package.loaded['configs.plugins.conform'] = nil
    conform.formatters = {}
    conform.formatters_by_ft = {}
    for name, script in pairs(STUBS) do
      conform.formatters[name] = {
        inherit = false,
        command = 'sh',
        args = { '-c', script, 'sh', '$FILENAME', join(root, 'job') },
        stdin = not name:find('_file'),
      }
    end
    require('configs.plugins.conform')
  end

  local function runs()
    local path = join(root, 'job.runs')
    return fs_stat(path) and #vim.fn.readfile(path) or 0
  end

  local function release()
    h.write_file(join(root, 'job.release'), '')
  end

  local function wait_for_run(count)
    wait_until('formatter did not start', function()
      return runs() >= (count or 1)
    end)
  end

  -- Waits for all formatters, then lets Conform apply and write their results.
  local function settle()
    wait_until('formatter did not finish', function()
      return active == 0
    end)
    vim.wait(50)
  end

  local function edit(name, lines)
    local path = join(root, name)
    h.write_file(path, 'old\n')
    local bufnr = h.edit(path)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines or { 'raw' })
    -- Close the undo block, as returning to the main loop does for a typed edit.
    vim.bo[bufnr].undolevels = vim.bo[bufnr].undolevels
    return bufnr, path
  end

  local function save()
    vim.cmd('silent write')
  end

  before_each(function()
    h.reset_to_scratch()
    root = h.mktemp_root(h.new_base(), 'format on save')
    modules, messages, writes = {}, {}, {}
    conform = require('conform')
    vim.uv.fs_statfs = function()
      return { type = 0xEF53 } -- ext4
    end
    vim.notify = function(message)
      messages[#messages + 1] = message
    end
    vim.api.nvim_create_augroup('format-on-save-test', { clear = true })
    vim.api.nvim_create_autocmd('BufWritePost', {
      group = 'format-on-save-test',
      callback = function(args)
        writes[#writes + 1] = args.match
      end,
    })
    active = 0
    -- Count processes here. A handler for Conform's own events would cause the modeline fault itself.
    processes = {}
    vim.system = function(command, options, on_exit)
      active = active + 1
      processes[#processes + 1] = system(command, options, function(result)
        active = active - 1
        on_exit(result)
      end)
      return processes[#processes]
    end
    load_config({
      php = { 'gated_file' },
      cs = { 'gated_stdin' },
      blade = { 'hanging' },
      lua = { 'fast' },
    })
  end)

  after_each(function()
    vim.notify = notify
    vim.uv.fs_statfs = fs_statfs
    release()
    for _, process in ipairs(processes) do
      process:kill('sigkill')
    end
    pcall(settle)
    vim.system = system
    h.reset_to_scratch()
    vim.api.nvim_del_augroup_by_name('format-on-save-test')
    pcall(vim.api.nvim_del_augroup_by_name, 'dotfiles-format-after-save')
    pcall(vim.api.nvim_del_augroup_by_name, 'Conform')
    for name, module in pairs(modules) do
      package.loaded[name] = module or nil
    end
    require('configs.project.tooling').invalidate()
  end)

  it('formats fast filetypes before the only write', function()
    local bufnr, path = edit('a.lua')
    save()
    assert.equals('done', read(path))
    assert.is_false(vim.bo[bufnr].modified)
    assert.equals(1, #writes)
  end)

  for _, name in ipairs({ 'a.php', 'a.cs' }) do
    it('writes ' .. name .. ' at once and formats it in the background', function()
      local bufnr, path = edit(name)
      save()
      assert.equals('raw', read(path))
      assert.is_false(vim.bo[bufnr].modified)
      wait_for_run()
      release()
      wait_until('file was not formatted', function()
        return read(path) == 'done'
      end)
      settle()
      assert.is_false(vim.bo[bufnr].modified)
      assert.equals(1, runs())
      assert.equals(2, #writes)

      -- Formatting is one undo step, separate from the edit.
      vim.cmd('silent undo')
      assert.same({ 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
      vim.cmd('silent undo')
      assert.same({ 'old' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    end)
  end

  it('does not write a second time when the file is already formatted', function()
    local bufnr = edit('a.php', { 'clean' })
    save()
    wait_for_run()
    release()
    settle()
    assert.equals(1, #writes)
  end)

  for name, change in pairs({
    typed = function(bufnr)
      vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { 'typed' })
      return { 'raw', 'typed' }
    end,
    undone = function()
      vim.cmd('silent undo')
      return { 'old' }
    end,
  }) do
    it('keeps text ' .. name .. ' while the formatter runs', function()
      local bufnr, path = edit('a.php')
      save()
      wait_for_run()
      local expected = change(bufnr)
      release()
      settle()
      assert.same(expected, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
      assert.is_true(vim.bo[bufnr].modified)
      assert.equals('raw', read(path))
      assert.same({}, messages)
    end)
  end

  it('formats the text of the last of two quick saves', function()
    local bufnr, path = edit('a.php')
    save()
    wait_for_run()
    vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { 'raw second' })
    save()
    wait_for_run(2)
    release()
    wait_until('file was not formatted', function()
      return read(path) == 'done\ndone second'
    end)
    settle()
    assert.equals(3, #writes)
    assert.same({}, messages)
  end)

  it('ignores a replaced run after another buffer has finished', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.cs')
    save()
    wait_for_run()
    local _, other = edit('b.php')
    save()
    wait_until('other file was not formatted', function()
      return read(other) == 'done'
    end)
    vim.cmd.buffer(bufnr)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'raw second' })
    save()
    vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { 'typed' })
    release()
    settle()
    assert.equals('raw second', read(path))
    assert.is_true(vim.bo[bufnr].modified)
    assert.same({}, messages)
  end)

  it('formats the second save while the formatter of the first one hangs', function()
    conform.formatters_by_ft.php = { 'hanging' }
    local bufnr, path = edit('a.php', { 'raw', 'raw' })
    save()
    wait_for_run()
    conform.formatters_by_ft.php = { 'fast' }
    save()
    wait_until('file was not formatted', function()
      return read(path) == 'done\ndone'
    end)
    assert.same({ 'done', 'done' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.equals(3, #writes)
  end)

  for name, command in pairs({
    ['another file'] = 'write copy.php',
    ['another encoding'] = 'write ++enc=latin1',
  }) do
    it('keeps the text after a save to ' .. name .. ' while a formatter runs', function()
      vim.cmd.lcd({ args = { root }, magic = { file = false } })
      local lines = { 'raw 1', 'raw 2', 'raw \u{e9}' }
      local bufnr, path = edit('a.php', lines)
      save()
      wait_for_run()
      local undo = vim.fn.undotree().seq_last
      conform.formatters_by_ft.php = { 'failing' }
      vim.cmd('silent ' .. command)
      local bytes = vim.fn.readblob(path)
      conform.formatters_by_ft.php = { 'gated_file' }
      if name == 'another encoding' then
        release()
        settle()
        assert.equals(bytes, vim.fn.readblob(path))
      end
      assert.same(lines, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
      assert.equals(undo, vim.fn.undotree().seq_last)
    end)
  end

  for _, case in ipairs({
    { name = 'a.lua', comment = '--' },
    { name = 'a.php', comment = '//' },
  }) do
    it('keeps an option that the modeline of ' .. case.name .. ' would reset', function()
      conform.formatters_by_ft.php = { 'fast' }
      local bufnr, path =
        edit(case.name, { 'raw', case.comment .. ' vim: set textwidth=80 shiftwidth=8:' })
      vim.bo[bufnr].modeline = true
      vim.bo[bufnr].textwidth = 100
      vim.bo[bufnr].shiftwidth = 2
      save()
      settle()
      assert.equals('done', vim.fn.readfile(path)[1])
      assert.same({ 100, 2 }, { vim.bo[bufnr].textwidth, vim.bo[bufnr].shiftwidth })
    end)
  end

  it('formats the whole file while text is selected', function()
    local bufnr, path = edit('a.php', { 'raw 1', 'raw 2', 'raw 3' })
    save()
    wait_for_run()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.cmd('normal! V')
    release()
    settle()
    vim.cmd.normal({ args = { vim.keycode('<Esc>') }, bang = true })
    assert.equals('done 1\ndone 2\ndone 3', read(path))
    assert.is_false(vim.bo[bufnr].modified)
  end)

  it('keeps cursors, views, marks and folds in both windows of a buffer', function()
    local lines = {}
    for index = 1, 200 do
      lines[index] = 'line ' .. index
    end
    lines[150] = 'raw'
    local bufnr = edit('a.php', lines)
    vim.api.nvim_win_set_cursor(0, { 100, 3 })
    vim.cmd('normal! mazt')
    vim.wo.foldmethod = 'manual'
    vim.cmd('20,30fold')
    local first = vim.api.nvim_get_current_win()
    vim.cmd('split')
    vim.api.nvim_win_set_cursor(0, { 180, 2 })
    vim.cmd('normal! zt')
    local second_before = vim.fn.winsaveview()
    local before = vim.api.nvim_win_call(first, vim.fn.winsaveview)
    save()
    wait_for_run()
    release()
    wait_until('buffer was not formatted', function()
      return vim.api.nvim_buf_get_lines(bufnr, 149, 150, false)[1] == 'done'
    end)
    settle()
    local after = vim.fn.winsaveview()
    assert.same({ second_before.lnum, second_before.col, second_before.topline }, {
      after.lnum,
      after.col,
      after.topline,
    })
    vim.api.nvim_set_current_win(first)
    after = vim.fn.winsaveview()
    assert.same({ before.lnum, before.col, before.topline }, {
      after.lnum,
      after.col,
      after.topline,
    })
    assert.equals(100, vim.fn.line("'a"))
    assert.equals(20, vim.fn.foldclosed(25))
  end)

  it('formats a buffer that is hidden meanwhile', function()
    local bufnr, path = edit('a.php')
    save()
    wait_for_run()
    vim.cmd('enew')
    release()
    wait_until('file was not formatted', function()
      return read(path) == 'done'
    end)
    settle()
    assert.is_false(vim.bo[bufnr].modified)
  end)

  for _, command in ipairs({ 'bdelete', 'bwipeout' }) do
    it('leaves the saved file alone after :' .. command, function()
      local bufnr, path = edit('a.php')
      save()
      wait_for_run()
      vim.cmd(command)
      release()
      settle()
      assert.equals('raw', read(path))
      assert.is_false(vim.api.nvim_buf_is_loaded(bufnr))
      assert.same({}, vim.fn.glob(join(root, '.conform.*'), true, true))
      assert.same({}, messages)
    end)
  end

  it('keeps a file that another program changes or deletes meanwhile', function()
    for _, change in ipairs({
      function(path)
        h.write_file(path, 'external\n')
      end,
      function(path)
        assert(vim.uv.fs_unlink(path))
      end,
    }) do
      vim.fn.delete(join(root, 'job.release'))
      vim.fn.delete(join(root, 'job.runs'))
      local bufnr, path = edit('a.php')
      save()
      wait_for_run()
      change(path)
      local expected = fs_stat(path) and read(path)
      release()
      settle()
      assert.equals(expected, fs_stat(path) and read(path))
      assert.same({ 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
      assert.is_false(vim.bo[bufnr].modified)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
  end)

  it('does not touch the original file on :write to another one', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    local copy = join(root, 'copy.php')
    vim.cmd('silent write ' .. vim.fn.fnameescape(copy))
    settle()
    assert.equals('done', read(copy))
    assert.equals('old', read(path))
    assert.same({ copy }, writes)
  end)

  it('formats each file of :wa once and at most eight in the background', function()
    local buffers = {}
    for index = 1, 10 do
      buffers[index] = edit(index .. '.cs')
    end
    vim.cmd('silent wall')
    -- The others were stopped by the limit for formatting before the write.
    wait_until('wrong number of background formatters', function()
      return active == 8
    end)
    wait_for_run(8)
    release()
    settle()
    local formatted = vim.tbl_filter(function(bufnr)
      return read(vim.api.nvim_buf_get_name(bufnr)) == 'done'
    end, buffers)
    assert.equals(8, #formatted)
    assert.is_true(runs() <= 10)
  end)

  it('does not touch the original file when a write to another one loads Conform', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    -- lazy.nvim replays BufWritePre with the buffer's own name.
    vim.api.nvim_exec_autocmds('BufWritePre', { group = 'Conform', buffer = bufnr })
    vim.cmd('silent noautocmd write ' .. vim.fn.fnameescape(join(root, 'copy.php')))
    vim.api.nvim_exec_autocmds('BufWritePost', {
      group = 'Conform',
      pattern = join(root, 'copy.php'),
    })
    settle()
    assert.equals('old', read(path))
    assert.is_true(vim.bo[bufnr].modified)
  end)

  it('formats before a forced write of a read-only file', function()
    if vim.uv.getuid() == 0 then
      pending('needs a file that this user cannot write')
      return
    end
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    assert(vim.uv.fs_chmod(path, 292))
    vim.cmd('silent write!')
    settle()
    assert.equals('done', read(path))
    assert.equals(1, #writes)
  end)

  it('formats before the write when the project asks for it', function()
    h.write_json(join(root, '.nvim', 'tooling.json'), {
      defaults = { format_on_save = 'before' },
    })
    conform.formatters_by_ft.php = { 'slow' }
    local bufnr, path = edit('a.php')
    save()
    assert.equals('done', read(path))
    settle()
    assert.equals(1, #writes)
    assert.same({}, messages)
  end)

  it('follows the project policy that turns formatting off', function()
    h.write_json(join(root, '.nvim', 'tooling.json'), {
      filetypes = { php = { format_on_save = false } },
    })
    local bufnr, path = edit('a.php')
    save()
    settle()
    assert.equals('raw', read(path))
    assert.equals(0, runs())
  end)

  it('formats before the write when the project adds a second formatter', function()
    conform.formatters_by_ft.php = { 'fast' }
    h.write_json(join(root, '.nvim', 'tooling.json'), {
      filetypes = { php = { formatters = { 'growing' } } },
    })
    local bufnr, path = edit('a.php')
    save()
    assert.equals('done\nx', read(path))
    assert.is_false(vim.bo[bufnr].modified)
    assert.equals(1, #writes)
  end)

  it('formats before the write unless the file system is known to be local', function()
    conform.formatters_by_ft.php = { 'fast' }
    local ext4, v9fs, nfs = { type = 0xEF53 }, { type = 0x01021997 }, { type = 0x6969 }
    for _, case in ipairs({
      { file = v9fs, directory = v9fs },
      { file = nfs, directory = nfs },
      { file = v9fs, directory = ext4 }, -- a symlink to a Windows drive
      {},
    }) do
      vim.uv.fs_statfs = function(path)
        return path:find('%.php$') and case.file or case.directory
      end
      writes = {}
      local _, path = edit('a.php')
      save()
      assert.equals('done', read(path))
      assert.equals(1, #writes)
    end
  end)

  for option, value in pairs({
    fileencoding = 'latin1',
    fileformat = 'dos',
    bomb = true,
    binary = true,
    endofline = false,
  }) do
    it('leaves a new ' .. option .. ' for the next save', function()
      local bufnr, path = edit('a.php', { 'raw \u{e9}' })
      save()
      wait_for_run()
      local bytes = vim.fn.readblob(path)
      vim.bo[bufnr][option] = value
      local modified = vim.bo[bufnr].modified -- Neovim does not set it for every option.
      release()
      settle()
      assert.equals(bytes, vim.fn.readblob(path))
      assert.equals(value, vim.bo[bufnr][option])
      assert.equals(modified, vim.bo[bufnr].modified)
      assert.same({}, messages)
      save()
      settle()
      assert.are_not.equal(bytes, vim.fn.readblob(path))
    end)
  end

  it('reports a failing formatter once and leaves the file as saved', function()
    conform.formatters_by_ft.cs = { 'failing' }
    local bufnr, path = edit('a.cs')
    for _ = 1, 2 do
      save()
      settle()
    end
    assert.equals('raw', read(path))
    assert.is_false(vim.bo[bufnr].modified)
    assert.equals(1, #messages)
    assert.matches('ConformInfo', messages[1], 1, true)
  end)

  it('ignores empty output', function()
    conform.formatters_by_ft.php = { 'empty' }
    local bufnr, path = edit('a.php')
    save()
    settle()
    assert.equals('raw', read(path))
    assert.same({ 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  end)

  it('formats a buffer again after the second write failed', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    save()
    vim.bo[bufnr].readonly = true
    -- Conform's error reaches the test through vim.wait.
    pcall(settle)
    pcall(vim.wait, 100)
    assert.equals('raw', read(path))
    vim.bo[bufnr].readonly = false
    -- The first save after the failure looks like the second write that never started.
    for _, text in ipairs({ 'raw again', 'raw at last' }) do
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { text })
      save()
    end
    wait_until('file was not formatted', function()
      return read(path) == 'done at last'
    end)
  end)

  it('formats once when an earlier handler waits during the second write', function()
    vim.api.nvim_create_autocmd('BufWritePre', {
      group = 'format-on-save-test',
      callback = function()
        vim.wait(5)
      end,
    })
    load_config({ php = { 'growing' } }) -- Registers its own handler after this one.
    local _, path = edit('a.php')
    save()
    wait_for_run()
    settle()
    settle()
    assert.equals(1, runs())
    assert.equals('raw\nx', read(path))
  end)

  it('does not write a modified buffer on :doautocmd BufWritePost', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    vim.cmd('doautocmd BufWritePost')
    vim.wait(200)
    assert.equals('old', read(path))
    assert.is_true(vim.bo[bufnr].modified)
  end)

  it('keeps range formatting synchronous', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php', { 'raw', 'keep', 'keep', 'raw' })
    conform.format({ bufnr = bufnr, range = { start = { 1, 0 }, ['end'] = { 1, 3 } } })
    assert.same({ 'done', 'keep', 'keep', 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.equals('old', read(path))
  end)

  -- Runs `command` in a new Neovim directly after an edit and returns the files it leaves behind.
  local function quit_with(command, mode, names)
    local child = join(root, 'child.lua')
    for _, name in ipairs(names) do
      h.write_file(join(root, name), 'raw\n')
    end
    h.write_file(
      child,
      ([[
        package.loaded['configs.lsp'] = { formatters = { php = { 'stub' } } }
        vim.o.hidden = true
        vim.uv.fs_statfs = function()
          return { type = 0xEF53 } -- ext4
        end
        require('conform').formatters.stub = {
          inherit = false,
          command = 'sh',
          args = { '-c', %q, 'sh', '$FILENAME', %q },
          stdin = %s,
        }
        require('configs.plugins.conform')
        vim.schedule(function()
          vim.cmd('bufdo call append(line("$"), "raw")')
          vim.cmd(%q)
        end)
      ]]):format(STUBS[mode], join(root, 'job'), tostring(not mode:find('_file')), command)
    )
    local args = { vim.v.progpath, '--headless', '--noplugin', '-u' }
    local init = vim.g.project_settings_test_repo_root .. '/tests/plenary/minimal_init.lua'
    vim.list_extend(args, { init, '-c', 'luafile ' .. vim.fn.fnameescape(child) })
    for _, name in ipairs(names) do
      args[#args + 1] = join(root, name)
    end
    local result = vim.system(args, { text = true }):wait(20000)
    assert.equals(0, result.code, result.stderr)
  end

  for _, command in ipairs({ 'wq', 'x', 'normal! ZZ' }) do
    it('formats the file before leaving with :' .. command, function()
      quit_with(command, 'quick_file', { 'a.php' })
      assert.equals('done\ndone', read(join(root, 'a.php')))
    end)
  end

  it('formats all files before leaving with :wqa', function()
    quit_with('wqa', 'quick_file', { 'a.php', 'b.php' })
    assert.equals('done\ndone', read(join(root, 'a.php')))
    assert.equals('done\ndone', read(join(root, 'b.php')))
  end)

  it('keeps the saved text when a formatter hangs on exit', function()
    quit_with('wq', 'hanging_file', { 'a.php' })
    vim.uv.kill(assert(tonumber(read(join(root, 'job.pids')))), 'sigkill')
    assert.equals('raw\nraw', read(join(root, 'a.php')))
  end)
end)
