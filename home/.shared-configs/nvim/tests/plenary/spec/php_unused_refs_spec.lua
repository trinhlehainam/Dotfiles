local config = require('configs.lsp.php').servers.intelephense
local server = require('intelephense_server')
local codelens = require('utils.lsp_codelens')
local Methods = vim.lsp.protocol.Methods
local lens_method = Methods.textDocument_codeLens
local resolve_method = Methods.codeLens_resolve

local function lens(line, symbol, title, column)
  local position = { line = line, character = column or 9 }
  return {
    range = { start = position, ['end'] = position },
    data = { symbol = symbol },
    command = title and { title = title },
  }
end

local function unused_diagnostics(bufnr)
  return vim.tbl_filter(function(diagnostic)
    return diagnostic.source == 'intelephense' and diagnostic.code == 'P1003'
  end, vim.diagnostic.get(bufnr))
end

describe('Intelephense unused reference diagnostics', function()
  local bufnr, client, session, respond, diagnostic_changes

  before_each(function()
    bufnr = vim.api.nvim_create_buf(false, false)
    vim.api.nvim_buf_set_name(bufnr, vim.fn.tempname() .. '.php')
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
      '<?php',
      'function unused() {}',
      'function ignored() {}',
      'function other() {}',
    })
    vim.bo[bufnr].filetype = 'php'
    -- Only displayed buffers get hints.
    vim.api.nvim_set_current_buf(bufnr)
    diagnostic_changes = 0
    vim.api.nvim_create_autocmd('DiagnosticChanged', {
      buffer = bufnr,
      callback = function()
        diagnostic_changes = diagnostic_changes + 1
      end,
    })
  end)

  local function attach()
    local transport, sessions = server({ codeLensProvider = { resolveProvider = true } }, respond)
    local id = assert(vim.lsp.start(
      vim.tbl_extend('force', config, {
        cmd = transport,
        name = 'intelephense',
      }),
      {
        bufnr = bufnr,
        reuse_client = function()
          return false
        end,
      }
    ))
    client = assert(vim.lsp.get_client_by_id(id))
    session = sessions[1]
    assert.is_true(
      vim.wait(1000, function()
        return client.initialized and vim.lsp.buf_is_attached(bufnr, id)
      end),
      'expected a real LSP attachment'
    )
  end

  after_each(function()
    vim.lsp.codelens.enable(false, { bufnr = bufnr })
    codelens.detach_all(bufnr)
    if client then
      local id = client.id
      client:stop(true)
      assert.is_true(
        vim.wait(1000, function()
          return vim.lsp.get_client_by_id(id) == nil
        end),
        'expected LSP exit and detach'
      )
      client = nil
    end
    vim.api.nvim_buf_delete(bufnr, { force = true })
    respond = nil
  end)

  local function request(method, symbol)
    assert.is_true(
      vim.wait(5000, function()
        return #session.requests > 0
      end),
      'expected ' .. method
    )
    local incoming = table.remove(session.requests, 1)
    assert.equals(method, incoming.method)
    if symbol then
      assert.equals(symbol, incoming.params.data.symbol)
    else
      assert.equals(vim.uri_from_bufnr(bufnr), incoming.params.textDocument.uri)
    end
    return incoming.reply, incoming.id
  end

  local function save()
    vim.api.nvim_exec_autocmds('BufWritePost', { buffer = bufnr })
  end

  local function edit(text)
    vim.api.nvim_buf_set_lines(bufnr, 2, 3, false, { text or 'function edited() {}' })
  end

  ---Attach to a server that has finished indexing.
  local function attach_indexed()
    attach()
    session.progress('begin')
    session.progress('end')
  end

  local function wait_for_change(previous)
    assert.is_true(
      vim.wait(1000, function()
        return diagnostic_changes > previous
      end),
      'expected a diagnostic update'
    )
  end

  local function assert_hint(column)
    local diagnostics = unused_diagnostics(bufnr)
    assert.equals(1, #diagnostics)
    local hint = diagnostics[1]
    assert.same(
      { 1, column or 9, "Symbol 'unused' is declared but not used.", vim.diagnostic.severity.HINT },
      {
        hint.lnum,
        hint.col,
        hint.message,
        hint.severity,
      }
    )
  end

  local function assert_no_request(duration)
    assert.is_false(
      vim.wait(duration or 900, function()
        return #session.requests ~= 0
      end, 10),
      'unexpected extra CodeLens or resolve request'
    )
  end

  local function share(lenses, err)
    request(lens_method)(err, lenses)
  end

  it('restores a hint after deleting and restoring its symbol', function()
    attach_indexed()
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '0 References'))
    assert_hint()

    local previous = diagnostic_changes
    vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, {})
    save()
    share({})
    wait_for_change(previous)
    assert.same({}, unused_diagnostics(bufnr))

    vim.api.nvim_buf_set_lines(bufnr, 1, 1, false, { 'function unused() {}' })
    save()
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '0 References'))
    assert_hint()
  end)

  it('publishes a UTF-16 hint at a byte column', function()
    local prefix = '/* 😀 */ function '
    vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { prefix .. 'unused() {}' })
    attach_indexed()
    local utf16_column = vim.str_utfindex(prefix, 'utf-16', #prefix)
    share({ lens(1, 'unused', '0 References', utf16_column) })
    assert_hint(#prefix)
  end)

  it('waits until indexing ends, then asks the renderers and the hints again', function()
    attach()
    codelens.set_context(bufnr, 'diffview', 'eol')
    share({})
    session.progress('begin')
    vim.api.nvim_exec_autocmds('BufWinEnter', { buffer = bufnr })
    assert_no_request(400)

    session.progress('end')
    share({ lens(1, 'unused', '0 References') })
    share({ lens(1, 'unused', '0 References') })
    assert_hint()

    -- Later runs neither repeat finished counts nor ask renderers.
    session.progress('begin')
    session.progress('end')
    assert_no_request(400)
  end)

  it('drops a refresh that indexing interrupts and repeats it afterwards', function()
    attach_indexed()
    share({ lens(1, 'unused') })
    local early, id = request(resolve_method, 'unused')
    session.progress('begin')
    assert.same({ id }, session.cancelled)
    early(nil, lens(1, 'unused', '0 References'))
    assert.same({}, unused_diagnostics(bufnr))

    session.progress('end')
    share({ lens(1, 'unused', '1 Reference') })
    wait_for_change(0)
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it('reuses the counts already drawn and publishes the rest together', function()
    attach_indexed()
    codelens.set_context(bufnr, 'diffview', 'eol')
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '0 References'))

    share({ lens(1, 'unused'), lens(2, 'ignored'), lens(3, 'other') })
    local ignored = request(resolve_method, 'ignored')
    request(resolve_method, 'other')(nil, lens(3, 'other', '2 References'))
    assert.same({}, unused_diagnostics(bufnr))
    ignored(nil, lens(2, 'ignored', '1 Reference'))
    assert_hint()
    assert.equals(1, diagnostic_changes)
  end)

  it('settles synchronous, failed and duplicate resolve replies exactly once', function()
    respond = function(method, params, reply)
      if method == resolve_method and params.data.symbol == 'unused' then
        reply(nil, lens(1, 'unused', '0 References'))
        return false
      end
    end
    attach_indexed()
    share({ lens(1, 'unused'), lens(2, 'ignored'), lens(3, 'other') })
    request(resolve_method, 'unused')
    local failed = request(resolve_method, 'ignored')
    local other = request(resolve_method, 'other')
    local ignored = lens(2, 'ignored', '0 References')
    failed({ code = -32603, message = 'resolve failed' }, ignored)
    failed(nil, ignored)
    assert.same({}, unused_diagnostics(bufnr))

    other(nil, lens(3, 'other', '0 References'))
    other(nil, ignored)
    local rows = vim.tbl_map(function(hint)
      return hint.lnum
    end, unused_diagnostics(bufnr))
    table.sort(rows)
    assert.same({ 1, 3 }, rows)
    assert.equals(1, diagnostic_changes)
    assert_no_request(300)
  end)

  it('cancels every running count and keeps the old hints at an edit', function()
    attach_indexed()
    share({ lens(1, 'unused', '0 References') })
    assert_hint()

    edit()
    save()
    share({ lens(1, 'unused'), lens(2, 'edited') })
    local late, id = request(resolve_method, 'unused')
    local _, other_id = request(resolve_method, 'edited')
    edit('function edited_again() {}')
    table.sort(session.cancelled)
    assert.same({ id, other_id }, session.cancelled)
    late(nil, lens(1, 'unused', '5 References'))
    assert_hint()
    assert_no_request(300)
  end)

  it('asks nothing while typing and once after a pause', function()
    attach_indexed()
    share({})
    for index = 1, 50 do
      edit('// edit ' .. index)
    end
    assert_no_request(300)
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
    assert_no_request(300)
  end)

  it('does not restart a running or finished refresh at a save', function()
    attach_indexed()
    share({ lens(1, 'unused') })
    local resolve = request(resolve_method, 'unused')
    save()
    assert_no_request(300)
    assert.same({}, session.cancelled)
    resolve(nil, lens(1, 'unused', '0 References'))
    assert_hint()
    save()
    assert_no_request(300)
  end)

  it('stops when the buffer is hidden and starts again when it is shown', function()
    attach_indexed()
    share({ lens(1, 'unused'), lens(2, 'ignored') })
    local resolve, id = request(resolve_method, 'unused')
    local _, other_id = request(resolve_method, 'ignored')
    vim.cmd.split()
    vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(false, true))
    assert.same({}, session.cancelled)

    vim.cmd.only()
    vim.wait(100)
    table.sort(session.cancelled)
    assert.same({ id, other_id }, session.cancelled)
    resolve(nil, lens(1, 'unused', '0 References'))
    edit()
    save()
    assert_no_request(300)

    vim.api.nvim_set_current_buf(bufnr)
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
  end)

  for _, method in ipairs({ lens_method, resolve_method }) do
    it('starts again once when something else cancels its ' .. method, function()
      attach_indexed()
      local _, id = request(lens_method)
      if method == resolve_method then
        session.cancelled = {}
        local previous = id
        vim.api.nvim_buf_set_lines(bufnr, 3, 4, false, { 'function another() {}' })
        save()
        local list
        list, id = request(lens_method)
        assert.is_not.equal(previous, id)
        list(nil, { lens(1, 'unused'), lens(2, 'ignored') })
        _, id = request(resolve_method, 'unused')
        request(resolve_method, 'ignored')
      end

      -- Neovim drops the reply to a cancelled request without calling its handler.
      client:cancel_request(id)
      share({ lens(1, 'unused', '0 References') })
      assert_hint()
      assert_no_request(300)
      save()
      assert_no_request(300)
    end)
  end

  it('ignores another provider finishing its lens request after a saved edit', function()
    attach_indexed()
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    share({ lens(1, 'unused', '0 References') })

    edit('unused();')
    save()
    -- The renderer waits longer after an edit and still holds the old lens here.
    vim.api.nvim_exec_autocmds('LspRequest', {
      buffer = bufnr,
      data = {
        client_id = client.id + 1,
        request_id = 1,
        request = { type = 'complete', method = lens_method, bufnr = bufnr },
      },
    })
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '1 Reference'))
    wait_for_change(1)
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it('does not reuse the old counts of a renderer that failed to refresh', function()
    attach()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    share({ lens(1, 'unused', '0 References') })
    session.progress('begin')
    session.progress('end')
    share(nil, { code = -32603, message = 'code lens failed' })
    assert.equals(1, #vim.lsp.codelens.get({ bufnr = bufnr }))

    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '1 Reference'))
    wait_for_change(0)
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it('counts again after a failed count at the next save', function()
    attach_indexed()
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')({ code = -32603, message = 'resolve failed' })
    assert.same({}, unused_diagnostics(bufnr))
    save()
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
  end)

  -- Either server can receive the request. Keep that one current and return the other.
  local function attach_replacement(start_server)
    local other, other_session = client, session
    start_server()
    save()
    assert.is_true(vim.wait(4000, function()
      return #other_session.requests + #session.requests > 0
    end))
    if #other_session.requests > 0 then
      other, client = client, other
      other_session, session = session, other_session
    end
    return other, other_session
  end

  it('starts again through another server when the counting one stops', function()
    attach_indexed()
    request(lens_method)
    local replacement, next_session = attach_replacement(attach_indexed)
    client:stop(true)
    client, session = replacement, next_session
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
  end)

  it('rechecks provisional counts when the counting server stops before indexing ends', function()
    attach()
    local replacement, next_session = attach_replacement(attach)
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
    client:stop(true)
    client, session = replacement, next_session
    session.progress('begin')
    session.progress('end')
    share({ lens(1, 'unused', '1 Reference') })
    assert.same({}, unused_diagnostics(bufnr))
    save()
    assert_no_request(300)
  end)

  it('uses fallback counts during indexing silence and corrects them on a late end', function()
    attach_indexed()
    share({})
    local now, offset = vim.uv.now, 0
    vim.uv.now = function()
      return now() + offset
    end
    session.progress('begin')
    edit('unused();')
    save()
    local waited = vim.wait(300, function()
      return #session.requests > 0
    end)
    offset = 20000
    session.progress('report')
    offset = 40000
    local reported = vim.wait(3300, function()
      return #session.requests > 0
    end)
    offset = 60000
    local ok, err = pcall(function()
      -- The renderer can also have counted before the index was complete.
      vim.lsp.codelens.enable(true, { bufnr = bufnr })
      share({ lens(1, 'unused', '0 References') })
      share({ lens(1, 'unused') })
      assert_hint()
      save()
      assert_no_request(300)
    end)
    vim.uv.now = now
    assert.is_false(waited)
    assert.is_false(reported)
    assert.is_true(ok, err)
    session.progress('end')
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '1 Reference'))
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it('counts again when the first indexing ends after its time limit', function()
    attach()
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
    vim.api.nvim_exec_autocmds('BufWinEnter', { buffer = bufnr })
    save()
    assert_no_request(300)
    session.progress('begin')
    session.progress('end')
    share({ lens(1, 'unused', '1 Reference') })
    wait_for_change(1)
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it('keeps the hints when the server fails and retries at the next save', function()
    attach_indexed()
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
    edit()
    save()
    share(nil, { code = -32603, message = 'code lens failed' })
    assert_hint()
    save()
    share({ lens(1, 'unused', '1 Reference') })
    wait_for_change(1)
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it('cancels the running count when the server detaches', function()
    attach_indexed()
    share({ lens(1, 'unused') })
    local late, id = request(resolve_method, 'unused')
    vim.lsp.buf_detach_client(bufnr, client.id)
    assert.same({ id }, session.cancelled)
    late(nil, lens(1, 'unused', '0 References'))
    assert.same({}, unused_diagnostics(bufnr))
  end)
end)
