describe('tmux plugin startup', function()
  local repo_home = vim.fn.fnamemodify(vim.g.project_settings_test_repo_root, ':h:h')
  local home, env, client, output

  local function tmux(...)
    local command = { home .. '/bin/tmux', ... }
    return vim.system(command, { env = env, clear_env = true, text = true, timeout = 5000 }):wait()
  end

  local function exists(name)
    return vim.fn.filereadable(home .. '/' .. name) == 1
  end

  local function script(path, lines)
    vim.fn.writefile(lines, home .. '/' .. path)
    vim.fn.setfperm(home .. '/' .. path, 'rwxr-xr-x')
  end

  before_each(function()
    home = vim.fn.tempname()
    env = {
      HOME = home,
      PATH = home .. '/bin:' .. vim.env.PATH,
      TERM = 'xterm-256color',
      SHELL = '/bin/sh',
    }
    vim.fn.mkdir(home .. '/bin', 'p')
    vim.fn.mkdir(home .. '/.tmux/plugins/tpm', 'p')
    -- Force the launcher, the test and every plugin onto the same private socket.
    script('bin/tmux', {
      '#!/bin/sh',
      '[ "$1" != -N ] || [ ! -e "$HOME/legacy" ] || exit 1',
      'exec ' .. vim.fn.shellescape(vim.fn.exepath('tmux')) .. ' -S "$HOME/tmux.sock" "$@"',
    })
    local config = vim.fn.readfile(repo_home .. '/dot_tmux.conf')
    table.insert(config, [[set -g default-command 'echo FIRST_PANE; exec sleep 30']])
    vim.fn.writefile(config, home .. '/.tmux.conf')

    -- Gate completion on a file so tests can check ordering without timing startup.
    -- Bound the wait and the number of runs even if a regression revives the server.
    script('.tmux/plugins/tpm/tpm', {
      '#!/usr/bin/env bash',
      'echo run >> "$HOME/runs"',
      '[ "$(wc -l < "$HOME/runs")" -lt 3 ] || exit 1',
      'while [ -d "$HOME" ] && [ ! -e "$HOME/continue" ] && [ "$SECONDS" -lt 30 ]; do',
      '  sleep 0.05',
      'done',
      '"$0-child"',
      'touch "$HOME/finished"',
    })
    -- Real TPM calls start-server in a child Bash script.
    script('.tmux/plugins/tpm/tpm-child', {
      '#!/usr/bin/env bash',
      [[tmux start-server \; set -g status-style fg=blue \; bind F display-message plugin \; set -g @loaded yes]],
    })
  end)

  after_each(function()
    vim.fn.writefile({}, home .. '/continue')
    tmux('kill-server')
    if client then
      vim.fn.jobstop(client)
      vim.fn.jobwait({ client }, 1000)
      client = nil
    end
    vim.fn.delete(home, 'rf')
  end)

  local function launch(command, shell)
    shell = shell or 'bash'
    local clean = shell == 'zsh' and '-f' or '--norc'
    output = ''
    client = vim.fn.jobstart({
      shell,
      clean,
      '-ic',
      '. "$1"; ' .. command,
      shell,
      repo_home .. '/dot_' .. shell .. '_aliases',
    }, {
      pty = true,
      env = env,
      clear_env = true,
      on_stdout = function(_, data)
        output = output .. table.concat(data, '\n')
      end,
    })
    assert.is_true(client > 0)
  end

  local function wait_for_file(name)
    assert.is_true(
      vim.wait(5000, function()
        return exists(name)
      end, 20),
      name .. ' missing: ' .. output
    )
  end

  local function start()
    launch('tmux')
    assert.is_true(
      vim.wait(5000, function()
        return output:find('FIRST_PANE', 1, true) ~= nil
      end, 20),
      output
    )
    wait_for_file('runs')
  end

  local function finish()
    vim.fn.writefile({}, home .. '/continue')
    wait_for_file('finished')
  end

  local function check_overrides()
    assert.equals('fg=red', vim.trim(tmux('show-options', '-gv', 'status-style').stdout))
    assert.matches('display%-message mine', tmux('list-keys', '-T', 'prefix').stdout)
  end

  for _, shell in ipairs({ 'bash', 'zsh' }) do
    if vim.fn.executable(shell) == 1 then
      it(shell .. ' marks only a bare terminal launch and respects custom commands', function()
        script('bin/tmux', {
          '#!/bin/sh',
          'echo "${DOTFILES_TMUX_INTERACTIVE:-wait}" >> "$HOME/calls"',
        })
        launch(
          [[
          tmux
          tmux -V
          tmux </dev/null
          tmux >/dev/null
          function tmux { echo custom >> "$HOME/calls"; }
          . "$1"
          tmux
          unset -f tmux
          alias tmux=true
          . "$1"
          unalias tmux
          tmux
          touch "$HOME/recorded"
        ]],
          shell
        )
        wait_for_file('recorded')
        assert.same(
          { '1', 'wait', 'wait', 'wait', 'custom', 'wait' },
          vim.fn.readfile(home .. '/calls')
        )
      end)
    end
  end

  it('draws a bare interactive launch before plugins finish', function()
    start()
    assert.is_false(exists('finished'))
    finish()
    assert.equals('yes', vim.trim(tmux('show-options', '-gv', '@loaded').stdout))
  end)

  it('keeps settings and bindings chained after a scripted launch', function()
    launch(
      [[tmux new-session -d \; set -g status-style fg=red \; bind F display-message mine && touch "$HOME/returned"]]
    )
    wait_for_file('runs')
    finish()
    wait_for_file('returned')
    check_overrides()
  end)

  it('waits for plugins again when reloading after an interactive launch', function()
    start()
    finish()
    local reload = home .. '/reload.conf'
    vim.fn.writefile({
      'source-file ~/.tmux.conf',
      'set -g status-style fg=red',
      'bind F display-message mine',
    }, reload)
    local result = tmux('source-file', reload)
    assert.equals(0, result.code, result.stderr)
    assert.equals(2, #vim.fn.readfile(home .. '/runs'))
    check_overrides()
  end)

  it('does not revive a server that exits while plugins load', function()
    start()
    assert.equals(0, tmux('kill-server').code)
    finish()
    vim.wait(300)
    assert.equals(1, #vim.fn.readfile(home .. '/runs'))
  end)

  it('keeps plugins on tmux without -N', function()
    vim.fn.writefile({}, home .. '/legacy')
    vim.fn.writefile({}, home .. '/continue')
    start()
    assert.equals('yes', vim.trim(tmux('show-options', '-gqv', '@loaded').stdout))
  end)

  it('opens the session picker while plugins are still loading', function()
    local sessionx = '.tmux/plugins/tmux-sessionx'
    vim.fn.mkdir(home .. '/' .. sessionx .. '/scripts', 'p')
    script(sessionx .. '/sessionx.tmux', { '#!/bin/sh', 'touch "$HOME/loaded"' })
    script(
      sessionx .. '/scripts/sessionx.sh',
      { '#!/bin/sh', '[ -e "$HOME/loaded" ] && touch "$HOME/opened"' }
    )
    start()
    vim.fn.chansend(client, '\1o')
    wait_for_file('opened')
    finish()
  end)

  it('themes the first window when plugins use the XDG path', function()
    local theme = home .. '/.config/tmux/plugins/tmux'
    vim.fn.mkdir(theme, 'p')
    vim.fn.writefile({ 'set -g @theme_options yes' }, theme .. '/catppuccin_options_tmux.conf')
    vim.fn.writefile({ 'set -gF @theme "#{@theme_options}"' }, theme .. '/catppuccin_tmux.conf')
    start()
    assert.equals('yes', vim.trim(tmux('show-options', '-gqv', '@theme').stdout))
    finish()
  end)

  it('reports a missing plugin manager on reload without covering the pane', function()
    start()
    finish()
    vim.fn.delete(home .. '/.tmux/plugins/tpm/tpm')
    vim.fn.chansend(client, '\1r')
    assert.is_true(vim.wait(5000, function()
      return output:find('TPM failed to load (exit status 127)', 1, true) ~= nil
    end, 20))
    -- A trailing success notice used to replace the error within a few milliseconds.
    assert.is_false(vim.wait(250, function()
      return output:find('Reloaded .tmux.conf', 1, true) ~= nil
    end, 20))
    assert.equals('', vim.trim(tmux('display-message', '-p', '#{pane_mode}').stdout))
  end)
end)
