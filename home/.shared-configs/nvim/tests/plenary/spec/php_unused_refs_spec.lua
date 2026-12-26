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
  local bufnr, client, session, respond, diagnostic_changes, original_get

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
    original_get = vim.lsp.codelens.get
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
      { bufnr = bufnr }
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
    vim.lsp.codelens.get = original_get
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
      vim.wait(1500, function()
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
    return incoming.reply
  end

  local function wait_for_change(previous)
    assert.is_true(
      vim.wait(500, function()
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

  it('restores a hint after deleting and restoring its symbol through the fallback', function()
    attach()
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '0 References'))
    assert_hint()

    local previous = diagnostic_changes
    vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, {})
    share({})
    wait_for_change(previous)
    assert.same({}, unused_diagnostics(bufnr))

    vim.api.nvim_buf_set_lines(bufnr, 1, 1, false, { 'function unused() {}' })
    share({ lens(1, 'unused') })
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '0 References'))
    assert_hint()
  end)

  it('resolves a native cached lens before publishing its UTF-16 hint at a byte column', function()
    local prefix = '/* 😀 */ function '
    vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { prefix .. 'unused() {}' })
    attach()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    local utf16_column = vim.str_utfindex(prefix, 'utf-16', #prefix)
    share({ lens(1, 'unused', nil, utf16_column) })
    local resolve = request(resolve_method, 'unused')
    assert.same({}, unused_diagnostics(bufnr))
    resolve(nil, lens(1, 'unused', '0 References', utf16_column))
    assert_hint(#prefix)
  end)

  it('completes an empty fallback response once without resolving anything', function()
    attach()
    local previous = diagnostic_changes
    share({})
    wait_for_change(previous)
    assert.same({}, unused_diagnostics(bufnr))
    assert_no_request()
    assert.equals(previous + 1, diagnostic_changes)
  end)

  it('keeps the original response intact when resolving only part of a batch', function()
    attach()
    local response = { lens(1, 'unused'), lens(2, 'ignored', '1 Reference') }
    local original = vim.deepcopy(response)
    share(response)
    request(resolve_method, 'unused')(nil, lens(1, 'unused', '0 References'))
    assert_hint()
    assert.same(original, response)
    assert.same({}, session.requests)
  end)

  it('publishes a delayed success after the first resolve is rejected', function()
    respond = function(method, params)
      if method == resolve_method and params.data.symbol == 'rejected' then
        return false
      end
    end
    attach()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    share({ lens(1, 'rejected'), lens(1, 'unused') })
    request(resolve_method, 'rejected')
    local reply = request(resolve_method, 'unused')
    assert.same({}, unused_diagnostics(bufnr))

    reply(nil, lens(1, 'unused', '0 References'))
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
    attach()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    share({ lens(1, 'unused'), lens(2, 'ignored'), lens(3, 'other') })
    request(resolve_method, 'unused')
    local failed = request(resolve_method, 'ignored')
    local late = request(resolve_method, 'other')
    local previous = diagnostic_changes
    local ignored = lens(2, 'ignored', '0 References')
    failed({ code = -32603, message = 'resolve failed' }, ignored)
    failed(nil, ignored)
    assert.same({}, unused_diagnostics(bufnr))
    assert.equals(0, previous)
    assert.equals(previous, diagnostic_changes)

    late(nil, lens(3, 'other', '0 References'))
    late(nil, ignored)
    local rows = vim.tbl_map(function(hint)
      return hint.lnum
    end, unused_diagnostics(bufnr))
    table.sort(rows)
    assert.same({ 1, 3 }, rows)
    assert.equals(previous + 1, diagnostic_changes)
  end)

  it('discards outstanding resolves after an edit and after a real LSP detach', function()
    attach()
    share({ lens(1, 'unused') })
    local after_edit = request(resolve_method, 'unused')
    vim.api.nvim_buf_set_lines(bufnr, 2, 3, false, { 'function edited() {}' })
    after_edit(nil, lens(1, 'unused', '0 References'))
    assert.same({}, unused_diagnostics(bufnr))

    share({ lens(1, 'unused') })
    local after_detach = request(resolve_method, 'unused')
    vim.lsp.buf_detach_client(bufnr, client.id)
    after_detach(nil, lens(1, 'unused', '0 References'))
    assert.same({}, unused_diagnostics(bufnr))
  end)

  it(
    'does no cache scans while typing and accepts identical data with new lens identity',
    function()
      local scans = 0
      vim.lsp.codelens.get = function(filter)
        scans = scans + 1
        return original_get(filter)
      end
      attach()
      for index = 1, 50 do
        vim.api.nvim_buf_set_lines(bufnr, 2, 3, false, { '// edit ' .. index })
      end
      assert_no_request(250)
      assert.equals(0, scans)

      vim.lsp.codelens.enable(true, { bufnr = bufnr })
      local unused = lens(1, 'unused', '0 References')
      share({ unused })
      wait_for_change(0)
      assert_hint()

      local previous = diagnostic_changes
      session.refresh_lenses()
      share({ vim.deepcopy(unused) })
      wait_for_change(previous)
      assert_hint()

      previous = diagnostic_changes
      assert.is_true(client:request(resolve_method, unused, function() end, bufnr))
      request(resolve_method, 'unused')(nil, unused)
      assert_no_request()
      assert.equals(previous, diagnostic_changes)
    end
  )

  it('falls back once without treating its own completion as a shared cache refresh', function()
    local scans = 0
    vim.lsp.codelens.get = function(filter)
      scans = scans + 1
      return original_get(filter)
    end
    attach()
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
    assert_no_request()
    assert.equals(0, scans)
    assert.equals(1, diagnostic_changes)
  end)

  it('rejects a completed shared request from before the latest edit', function()
    attach()
    codelens.set_context(bufnr, 'diffview', 'eol')
    local stale = request(lens_method)
    vim.api.nvim_buf_set_lines(bufnr, 2, 3, false, { '// changed' })
    stale(nil, { lens(1, 'unused', '0 References') })
    assert_no_request(350)
    assert.same({}, unused_diagnostics(bufnr))
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
  end)

  it('consumes both shared replies when requests overlap at the same buffer version', function()
    -- Neovim 0.13's native renderer cancels overlap. Drive two real requests
    -- with a cache provider that retains both, as the PHP handler allows.
    local cached = {}
    vim.lsp.codelens.get = function()
      return cached
    end
    attach()
    for _ = 1, 2 do
      local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
      assert.is_true(client:request(lens_method, params, function(_, result)
        cached = vim.tbl_map(function(item)
          return { lens = item, client_id = client.id }
        end, result)
      end, bufnr))
    end
    local first, second = request(lens_method), request(lens_method)
    first(nil, { lens(1, 'unused', '0 References') })
    wait_for_change(0)
    assert_hint()

    local previous = diagnostic_changes
    second(nil, {})
    wait_for_change(previous)
    assert.same({}, unused_diagnostics(bufnr))
    assert_no_request()
  end)

  it('falls back when a native response error leaves the old cache intact', function()
    attach()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    share({ lens(1, 'unused', '1 Reference') })
    wait_for_change(0)
    assert.same({}, unused_diagnostics(bufnr))

    local filter = { bufnr = bufnr, client_id = client.id }
    local previous = vim.lsp.codelens.get(filter)[1].lens
    session.refresh_lenses()
    share(nil, { code = -32603, message = 'code lens failed' })
    assert.is_true(rawequal(previous, vim.lsp.codelens.get(filter)[1].lens))
    share({ lens(1, 'unused', '0 References') })
    assert_hint()
  end)

  it('clears a hint on a fresh empty native response without a fallback', function()
    attach()
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    share({ lens(1, 'unused', '0 References') })
    wait_for_change(0)
    assert_hint()

    local previous = diagnostic_changes
    session.refresh_lenses()
    share({})
    wait_for_change(previous)
    assert.same({}, unused_diagnostics(bufnr))
    assert_no_request()
  end)
end)
