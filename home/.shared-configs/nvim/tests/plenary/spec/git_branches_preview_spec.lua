local child = require('child_nvim')

describe('git branches preview', function()
  it('shows the newest 200 commits as the plugin formats them', function()
    local root = vim.g.project_settings_test_repo_root
    local plugin = vim.env.SNACKS_DIR or (vim.fn.stdpath('data') .. '/lazy/snacks.nvim')
    local snacks_dir = assert(vim.uv.fs_realpath(plugin), 'snacks.nvim missing; set SNACKS_DIR')
    child.run({
      -- Seven picker sessions can exceed the default 10 s on Windows.
      timeout_ms = vim.fn.has('win32') == 1 and 40000 or 20000,
      init = ('local root, snacks_dir = %q, %q\n'):format(root, snacks_dir)
        .. [=[
local spec = dofile(root .. '/lua/plugins/snacks.lua')
spec.dir = snacks_dir
-- Frecency downloads sqlite3.dll on Windows when the child starts with an empty cache.
spec.opts.picker.matcher.frecency = false
require('lazy').setup({ spec }, dofile(vim.env.NVIM_TEST_RUNNER).lazy_options())

local function git(args, stdin)
  local command = vim.list_extend({ 'git', '-C', 'repo' }, args)
  local result = vim.system(command, { stdin = stdin, text = true }):wait()
  assert(result.code == 0, result.stderr)
end

-- Open the picker, move to a branch and return its preview once `expected` commits are listed.
local function preview(opts, label, expected)
  local picker = Snacks.picker.git_branches(opts)
  local function find()
    for index, item in ipairs(picker:items()) do
      if (item.branch or 'detached') == label then
        return index
      end
    end
  end
  -- The picker selects the current branch when it first shows, so move only after that.
  assert(vim.wait(3000, function()
    return picker.shown and not picker:is_active() and find()
  end, 5), 'branch not listed: ' .. label)
  picker.list:view(find())
  local lines, commits
  local complete = vim.wait(3000, function()
    lines, commits = {}, {}
    if picker.preview.item ~= picker:items()[find()] then
      return false
    end
    lines = vim.api.nvim_buf_get_lines(picker.preview.win.buf, 0, -1, false)
    for _, line in ipairs(lines) do
      commits[#commits + 1] = line:match('change (%d+) ')
    end
    return #commits == expected
  end, 5)
  picker:close()
  assert(complete, ('%s: expected %d commits, got %d'):format(label, expected, #commits))
  return lines, commits
end

function _G.nvim_test_check()
  vim.fn.mkdir('repo')
  git({ 'init', '-q' })
  local stream = {}
  for number = 1, 250 do
    local message = ('change %d'):format(number)
    stream[#stream + 1] = ('commit refs/heads/long\nmark :%d\ncommitter Dev <dev@example.com> %d +0000\ndata %d\n%s\n')
      :format(number, 1700000000 + number, #message, message)
  end
  -- Refs that Git could misread as a file or an option if passed by name.
  for name, mark in pairs({
    ['refs/heads/short'] = 5,
    ['refs/heads/file.txt'] = 6,
    ['refs/heads/--all'] = 7,
    ['refs/remotes/origin/remote'] = 8,
  }) do
    stream[#stream + 1] = ('reset %s\nfrom :%d\n\n'):format(name, mark)
  end
  git({ 'fast-import', '--quiet' }, table.concat(stream))
  git({ 'checkout', '-q', '--detach', 'long~240' })
  vim.fn.writefile({ 'same name as a branch' }, 'repo/file.txt')
  vim.cmd.cd('repo')

  local previewers = require('snacks.picker.preview')
  local cmd = previewers.cmd
  local full = preview({ preview = 'git_log' }, 'long', 250)
  local capped, commits = preview({}, 'long', 200)
  assert(commits[1] == '250' and commits[200] == '51', 'the newest commits must be kept')
  for index, line in ipairs(capped) do
    if line ~= '' then
      assert(line == full[index], 'line differs from the uncapped preview: ' .. line)
    end
  end

  preview({}, 'short', 5)
  preview({}, 'file.txt', 6)
  preview({}, '--all', 7)
  preview({}, 'detached', 10)
  preview({ all = true }, 'remotes/origin/remote', 8)
  assert(previewers.cmd == cmd, 'the previewer must be restored for other pickers')

  local original = previewers.git_log
  previewers.git_log = function() error('preview failed', 0) end
  local ok, err = pcall(spec.opts.picker.sources.git_branches.preview, {})
  previewers.git_log = original
  assert(not ok and err == 'preview failed', 'the preview error must be propagated')
  assert(previewers.cmd == cmd, 'a failed preview must also restore the command')
end
]=],
    })
  end)
end)
