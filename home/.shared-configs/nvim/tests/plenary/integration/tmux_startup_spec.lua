describe('tmux plugin startup', function()
  local repo_home = vim.fn.fnamemodify(vim.g.project_settings_test_repo_root, ':h:h')
  local home

  local function tmux(...)
    local path = home .. '/bin:' .. vim.env.PATH
    local env = { HOME = home, XDG_CONFIG_HOME = home, TMUX = '', PATH = path }
    local command = { vim.fn.exepath('tmux'), '-S', home .. '/tmux.sock', ... }
    return vim.system(command, { env = env, text = true, timeout = 5000 }):wait()
  end

  local function runs()
    local file = home .. '/runs'
    return vim.fn.filereadable(file) == 1 and #vim.fn.readfile(file) or 0
  end

  before_each(function()
    home = vim.fn.tempname()
    local tpm = home .. '/.tmux/plugins/tpm'
    vim.fn.mkdir(tpm, 'p')
    -- A revived server reads this file again, so -f would hide the failure.
    vim.fn.writefile(vim.fn.readfile(repo_home .. '/dot_tmux.conf'), home .. '/.tmux.conf')
    -- Like TPM, call start-server from a child script. Stop after three runs so a
    -- regression cannot keep reviving servers.
    vim.fn.writefile({
      '#!/usr/bin/env bash',
      'echo run >> "$HOME/runs"',
      '[ "$(wc -l < "$HOME/runs")" -lt 3 ] || exit 0',
      -- after_each may delete the home folder before this loop sees the file. A killed test
      -- run skips after_each, so stop waiting after 30 seconds as well.
      'while [ -d "$HOME" ] && [ ! -e "$HOME/continue" ] && [ "$SECONDS" -lt 30 ]; do',
      '  sleep 0.05',
      'done',
      '"${BASH_SOURCE[0]}-child"',
      'touch "$HOME/finished"',
    }, tpm .. '/tpm')
    vim.fn.writefile({
      '#!/usr/bin/env bash',
      'tmux start-server\\; set-option -g @loaded yes',
    }, tpm .. '/tpm-child')
    vim.fn.setfperm(tpm .. '/tpm', 'rwxr-xr-x')
    vim.fn.setfperm(tpm .. '/tpm-child', 'rwxr-xr-x')
  end)

  after_each(function()
    vim.fn.writefile({}, home .. '/continue')
    tmux('kill-server')
    vim.fn.delete(home, 'rf')
  end)

  local function start()
    -- The plugin manager waits for a file, so this returns only if it runs in the background.
    local result = tmux('new-session', '-d', 'sleep 30')
    assert.equals(0, result.code, result.stderr)
    assert.is_true(vim.wait(5000, function()
      return runs() == 1
    end, 20))
  end

  local function attach()
    local client = vim.fn.jobstart({ 'tmux', '-S', home .. '/tmux.sock', 'attach' }, {
      pty = true,
      env = { HOME = home, TMUX = '', TERM = 'xterm-256color' },
    })
    assert.is_true(vim.wait(5000, function()
      return vim.trim(tmux('list-clients').stdout) ~= ''
    end, 20))
    return client
  end

  local function finish()
    vim.fn.writefile({}, home .. '/continue')
    assert.is_true(vim.wait(5000, function()
      return vim.fn.filereadable(home .. '/finished') == 1
    end, 20))
  end

  it('opens the first window before plugins finish loading', function()
    start()
    finish()
    assert.equals('yes', vim.trim(tmux('show-options', '-gv', '@loaded').stdout))
  end)

  it('does not revive a server that exits while plugins load', function()
    start()
    assert.equals(0, tmux('kill-server').code)
    finish()
    vim.wait(300)
    assert.equals(1, runs())
  end)

  it('waits for plugins on tmux versions without -N', function()
    local config = home .. '/.tmux.conf'
    local lines = vim.fn.readfile(config)
    for index, line in ipairs(lines) do
      lines[index] = line:gsub('#{version}', '3.1c')
    end
    vim.fn.writefile(lines, config)
    vim.fn.mkdir(home .. '/bin')
    vim.fn.writefile({
      '#!/bin/sh',
      '[ "$1" != -N ] || exit 1',
      'exec ' .. vim.fn.shellescape(vim.fn.exepath('tmux')) .. ' "$@"',
    }, home .. '/bin/tmux')
    vim.fn.setfperm(home .. '/bin/tmux', 'rwxr-xr-x')
    vim.fn.writefile({}, home .. '/continue')
    assert.equals(0, tmux('new-session', '-d', 'sleep 30').code)
    assert.equals('yes', vim.trim(tmux('show-options', '-gqv', '@loaded').stdout))
  end)

  it('opens the session picker while plugins are still loading', function()
    local sessionx = home .. '/.tmux/plugins/tmux-sessionx'
    vim.fn.mkdir(sessionx .. '/scripts', 'p')
    vim.fn.writefile({ '#!/bin/sh', 'touch "$HOME/loaded"' }, sessionx .. '/sessionx.tmux')
    vim.fn.writefile(
      { '#!/bin/sh', '[ -e "$HOME/loaded" ] && touch "$HOME/opened"' },
      sessionx .. '/scripts/sessionx.sh'
    )
    vim.fn.setfperm(sessionx .. '/sessionx.tmux', 'rwxr-xr-x')
    vim.fn.setfperm(sessionx .. '/scripts/sessionx.sh', 'rwxr-xr-x')
    start()
    local client = attach()
    vim.fn.chansend(client, '\1o')
    local opened = vim.wait(5000, function()
      return vim.fn.filereadable(home .. '/opened') == 1
    end, 20)
    vim.fn.jobstop(client)
    assert.is_true(opened)
  end)

  it('themes the first window when plugins use the XDG path', function()
    local theme = home .. '/.config/tmux/plugins/tmux'
    vim.fn.mkdir(theme, 'p')
    vim.fn.writefile({ 'set -g @theme_options yes' }, theme .. '/catppuccin_options_tmux.conf')
    vim.fn.writefile({ 'set -gF @theme "#{@theme_options}"' }, theme .. '/catppuccin_tmux.conf')
    start()
    assert.equals('yes', vim.trim(tmux('show-options', '-gqv', '@theme').stdout))
  end)

  it('reports a missing plugin manager on reload without covering the pane', function()
    vim.fn.delete(home .. '/.tmux/plugins/tpm/tpm')
    assert.equals(0, tmux('new-session', '-d', 'sleep 30').code)
    local client = attach()
    tmux('source-file', home .. '/.tmux.conf')
    local reported = vim.wait(5000, function()
      return tmux('show-messages').stdout:find('TPM failed to load (exit status 127)', 1, true)
        ~= nil
    end, 20)
    local mode = vim.trim(tmux('display-message', '-p', '#{pane_mode}').stdout)
    vim.fn.jobstop(client)
    assert.is_true(reported)
    assert.equals('', mode)
  end)
end)
