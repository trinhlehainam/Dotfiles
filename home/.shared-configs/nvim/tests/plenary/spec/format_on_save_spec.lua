local h = require('project_settings_harness')

h.setup()

local join = vim.fs.joinpath
local fs_stat = vim.uv.fs_stat
local notify = vim.notify

-- Each stub replaces "raw" with "done" when the test creates the release file.
local GATED = [[
echo run >> "$2.runs"
while [ ! -e "$2.release" ]; do sleep 0.01; done
]]
local STUBS = {
  -- Edits a file in place, like PHP CS Fixer and Pint.
  gated_file = GATED .. 'sed -i.bak s/raw/done/ "$1"; rm -f "$1.bak"',
  -- Reads stdin and writes stdout, like CSharpier and blade-formatter.
  gated_stdin = 'text=$(cat)\n' .. GATED .. 'printf "%s\\n" "$text" | sed s/raw/done/',
  fast = 'sed s/raw/done/',
  -- Exceeds the usual limit for formatting before the write.
  slow = 'sleep 0.7; sed s/raw/done/',
  failing = 'cat >/dev/null; echo broken >&2; exit 1',
  empty = 'cat >/dev/null',
  -- Prints a complete line and then hangs, as a formatter killed halfway would.
  hanging = 'cat >/dev/null; echo partial; echo run >> "$2.runs"; exec sleep 60',
}

local function read(path)
  return table.concat(vim.fn.readfile(path), '\n')
end

local function wait_until(message, predicate, timeout)
  assert(vim.wait(timeout or 5000, predicate, 10), message)
end

describe('format on save', function()
  if vim.fn.has('win32') == 1 then
    pending('uses POSIX shell stubs')
    return
  end

  local conform, root, writes, messages, modules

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
        stdin = not name:find('file'),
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

  local function idle(bufnr)
    return function()
      local pid = vim.b[bufnr].conform_pid
      return not pid or vim.uv.kill(pid, 0) ~= 0
    end
  end

  -- Lets scheduled callbacks of a finished formatter run before asserting that nothing changed.
  local function settle(bufnr)
    wait_until('formatter did not finish', idle(bufnr))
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
    load_config({
      php = { 'gated_file' },
      cs = { 'gated_stdin' },
      blade = { 'hanging' },
      lua = { 'fast' },
    })
  end)

  after_each(function()
    vim.notify = notify
    release()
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
      settle(bufnr)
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
    settle(bufnr)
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
      settle(bufnr)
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
    settle(bufnr)
    assert.equals(3, #writes)
    assert.same({}, messages)
  end)

  it('drops the partial output of a formatter stopped by a second save', function()
    conform.formatters_by_ft.php = { 'hanging' }
    local bufnr, path = edit('a.php', { 'raw', 'raw' })
    save()
    wait_for_run()
    vim.wait(50)
    conform.formatters_by_ft.php = { 'gated_file' }
    save()
    wait_for_run(2)
    assert.same({ 'raw', 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    release()
    wait_until('file was not formatted', function()
      return read(path) == 'done\ndone'
    end)
    settle(bufnr)
    assert.equals(3, #writes)
  end)

  for name, command in pairs({
    ['another file'] = 'write copy.php',
    ['another encoding'] = 'write ++enc=utf-8',
  }) do
    it('drops partial output when a save to ' .. name .. ' stops the formatter', function()
      conform.formatters_by_ft.php = { 'hanging' }
      vim.cmd.lcd({ args = { root }, magic = { file = false } })
      local bufnr, path = edit('a.php', { 'raw 1', 'raw 2', 'raw 3' })
      save()
      wait_for_run()
      vim.wait(50)
      local undo = vim.fn.undotree().seq_last
      vim.cmd('silent ' .. command)
      settle(bufnr)
      assert.same({ 'raw 1', 'raw 2', 'raw 3' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
      assert.equals('raw 1\nraw 2\nraw 3', read(path))
      assert.equals(undo, vim.fn.undotree().seq_last)
      vim.cmd('silent undo')
      assert.same({ 'old' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    end)
  end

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
    settle(bufnr)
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
    settle(bufnr)
    assert.is_false(vim.bo[bufnr].modified)
  end)

  for _, command in ipairs({ 'bdelete', 'bwipeout' }) do
    it('leaves the saved file alone after :' .. command, function()
      local bufnr, path = edit('a.php')
      save()
      wait_for_run()
      local pid = vim.b[bufnr].conform_pid
      vim.cmd(command)
      release()
      wait_until('formatter did not finish', function()
        return vim.uv.kill(pid, 0) ~= 0
      end)
      vim.wait(50)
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
      settle(bufnr)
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
    settle(bufnr)
    assert.equals('done', read(copy))
    assert.equals('old', read(path))
    assert.same({ copy }, writes)
  end)

  it('formats at most eight files at a time in the background', function()
    conform.formatters_by_ft.php = { 'fast' }
    local first_write = {}
    vim.api.nvim_create_autocmd('BufWritePost', {
      group = 'format-on-save-test',
      callback = function(args)
        first_write[args.match] = first_write[args.match] or read(args.match)
      end,
    })
    local paths = {}
    for index = 1, 10 do
      local _
      _, paths[index] = edit(index .. '.php')
    end
    vim.cmd('silent wall')
    local in_background = vim.tbl_filter(function(path)
      return first_write[path] == 'raw'
    end, paths)
    assert.is_true(#in_background >= 8 and #in_background < 10)
    wait_until('files were not formatted', function()
      return vim.iter(paths):all(function(path)
        return read(path) == 'done'
      end)
    end)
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
    settle(bufnr)
    assert.equals('old', read(path))
    assert.is_true(vim.bo[bufnr].modified)
  end)

  it('formats before a forced write of a read-only file', function()
    if vim.uv.getuid() == 0 then
      pending('root can write any file')
      return
    end
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    assert(vim.uv.fs_chmod(path, 292))
    vim.cmd('silent write!')
    settle(bufnr)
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
    settle(bufnr)
    assert.equals(1, #writes)
    assert.same({}, messages)
  end)

  it('follows the project policy that turns formatting off', function()
    h.write_json(join(root, '.nvim', 'tooling.json'), {
      filetypes = { php = { format_on_save = false } },
    })
    local bufnr, path = edit('a.php')
    save()
    settle(bufnr)
    assert.equals('raw', read(path))
    assert.equals(0, runs())
  end)

  it('writes the result of project formatters when another one fails', function()
    conform.formatters_by_ft.php = { 'failing' }
    h.write_json(join(root, '.nvim', 'tooling.json'), {
      filetypes = { php = { formatters = { 'fast' } } },
    })
    local bufnr, path = edit('a.php')
    save()
    wait_until('file was not formatted', function()
      return read(path) == 'done'
    end)
    settle(bufnr)
    assert.is_false(vim.bo[bufnr].modified)
    assert.equals(2, #writes)
  end)

  it('reports a failing formatter once and leaves the file as saved', function()
    conform.formatters_by_ft.cs = { 'failing' }
    local bufnr, path = edit('a.cs')
    for _ = 1, 2 do
      save()
      settle(bufnr)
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
    settle(bufnr)
    assert.equals('raw', read(path))
    assert.same({ 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  end)

  it('stops and reports a formatter that hangs', function()
    -- Shorten the limit so that the test does not wait for the real one.
    local defer_fn = vim.defer_fn
    vim.defer_fn = function(callback)
      return defer_fn(callback, 200)
    end
    conform.formatters_by_ft.blade = { 'hanging', 'hanging' }
    local bufnr, path = edit('a.blade.php', { 'raw', 'raw' })
    vim.bo[bufnr].filetype = 'blade'
    save()
    wait_for_run()
    local pid = vim.b[bufnr].conform_pid
    wait_until('formatter still runs', function()
      return vim.uv.kill(pid, 0) ~= 0
    end)
    vim.defer_fn = defer_fn
    assert.equals('raw\nraw', read(path))
    assert.same({ 'raw', 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.equals(1, #messages)
    assert.matches('too long', messages[1], 1, true)
  end)

  it('formats a buffer again after the second write failed', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    save()
    vim.bo[bufnr].readonly = true
    -- Conform's error reaches the test through vim.wait.
    pcall(settle, bufnr)
    pcall(vim.wait, 100)
    assert.equals('raw', read(path))
    vim.bo[bufnr].readonly = false
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'raw again' })
    save()
    wait_until('file was not formatted', function()
      return read(path) == 'done again'
    end)
  end)

  describe('with a Conform that lacks a detail the background path needs', function()
    local runner = require('conform.runner')
    local format_async = runner.format_async
    local exec_autocmds = vim.api.nvim_exec_autocmds

    after_each(function()
      runner.format_async = format_async
      vim.api.nvim_exec_autocmds = exec_autocmds
    end)

    it('formats before the write if stale results are applied', function()
      runner.format_async = function(bufnr, formatters, range, opts, callback)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        runner.format_lines_async(bufnr, formatters, range, lines, opts, function(err, output)
          callback(err, runner.apply_format(bufnr, lines, output, nil, false, false, false))
        end)
      end
      load_config({ php = { 'fast' } })
      local bufnr, path = edit('a.php')
      save()
      assert.equals('done', read(path))
      settle(bufnr)
      assert.equals(1, #writes)
    end)

    it('formats before the write if no event follows a formatter', function()
      vim.api.nvim_exec_autocmds = function(event, opts)
        if opts.pattern ~= 'ConformFormatPost' then
          exec_autocmds(event, opts)
        end
      end
      load_config({ php = { 'fast' } })
      local bufnr, path = edit('a.php')
      save()
      assert.equals('done', read(path))
      settle(bufnr)
      assert.equals(1, #writes)
    end)
  end)

  it('keeps formatting in the background after a buffer is reopened meanwhile', function()
    local bufnr, path = edit('a.php')
    save()
    wait_for_run()
    vim.cmd('bdelete')
    bufnr = h.edit(path)
    release()
    vim.wait(200)
    assert.equals('raw', read(path))
    vim.fn.delete(join(root, 'job.release'))
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'raw again' })
    save()
    assert.equals('raw again', read(path))
  end)

  it('formats before the write once a formatter has no known process', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php')
    save()
    wait_until('file was not formatted', function()
      -- Simulates a Conform that stores the process under another name.
      vim.b[bufnr].conform_pid = nil
      return read(path) == 'done'
    end)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'raw again' })
    save()
    assert.equals('done again', read(path))
    assert.equals(3, #writes)
  end)

  it('keeps range formatting synchronous', function()
    conform.formatters_by_ft.php = { 'fast' }
    local bufnr, path = edit('a.php', { 'raw', 'keep', 'keep', 'raw' })
    conform.format({ bufnr = bufnr, range = { start = { 1, 0 }, ['end'] = { 1, 3 } } })
    assert.same({ 'done', 'keep', 'keep', 'raw' }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.equals('old', read(path))
  end)

  -- Runs `command` in a new Neovim directly after an edit and returns the files it leaves behind.
  local function quit_with(command, script, names)
    local child = join(root, 'child.lua')
    for _, name in ipairs(names) do
      h.write_file(join(root, name), 'raw\n')
    end
    h.write_file(
      child,
      ([[
        package.loaded['configs.lsp'] = { formatters = { php = { 'stub', 'stub2' } } }
        vim.o.hidden = true
        for _, name in ipairs({ 'stub', 'stub2' }) do
          require('conform').formatters[name] = {
            inherit = false,
            command = 'sh',
            args = { '-c', %q, 'sh', '$FILENAME', %q },
            stdin = false,
          }
        end
        require('configs.plugins.conform')
        vim.schedule(function()
          vim.cmd('bufdo call append(line("$"), "raw")')
          vim.cmd(%q)
        end)
      ]]):format(script, join(root, 'job'), command)
    )
    local args = { vim.v.progpath, '--headless', '--noplugin', '-u' }
    local init = vim.g.project_settings_test_repo_root .. '/tests/plenary/minimal_init.lua'
    vim.list_extend(args, { init, '-c', 'luafile ' .. vim.fn.fnameescape(child) })
    for _, name in ipairs(names) do
      args[#args + 1] = join(root, name)
    end
    local result = vim.system(args, { text = true }):wait(20000)
    assert.equals(0, result.code, result.stderr)
    assert.same({}, vim.fn.glob(join(root, '.conform.*'), true, true))
  end

  for _, command in ipairs({ 'wq', 'x', 'normal! ZZ' }) do
    it('formats the file before leaving with :' .. command, function()
      quit_with(command, 'sleep 0.1; sed -i.bak s/raw/done/ "$1"; rm "$1.bak"', { 'a.php' })
      assert.equals('done\ndone', read(join(root, 'a.php')))
    end)
  end

  it('formats all files before leaving with :wqa', function()
    quit_with('wqa', 'sleep 0.1; sed -i.bak s/raw/done/ "$1"; rm "$1.bak"', { 'a.php', 'b.php' })
    assert.equals('done\ndone', read(join(root, 'a.php')))
    assert.equals('done\ndone', read(join(root, 'b.php')))
  end)

  it('stops every hanging formatter of a chain on exit', function()
    quit_with('wq', 'echo $$ >> "$2.pids"; exec sleep 60', { 'a.php' })
    assert.equals('raw\nraw', read(join(root, 'a.php')))
    for _, pid in ipairs(vim.fn.readfile(join(root, 'job.pids'))) do
      assert.is_not_equal(0, vim.uv.kill(assert(tonumber(pid)), 0))
    end
  end)
end)
