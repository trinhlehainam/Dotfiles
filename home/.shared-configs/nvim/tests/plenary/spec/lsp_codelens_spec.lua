local codelens = require('utils.lsp_codelens')
local Methods = vim.lsp.protocol.Methods
local api = vim.api
local namespace = api.nvim_get_namespaces()['dotfiles.lsp.codelens']
local augroup = 'dotfiles-lsp-codelens'

local function lens(line, column, title, id)
  local position = { line = line, character = column }
  return {
    range = { start = position, ['end'] = position },
    command = title and { title = title },
    data = id and { id = id },
  }
end

local function eol(text)
  return { placement = 'eol', text = '  ' .. text }
end

local function rendered_rows(bufnr)
  local rows = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(bufnr, namespace, 0, -1, { details = true })) do
    local details = mark[4]
    local chunks = details.virt_text or (details.virt_lines or {})[1] or {}
    rows[mark[2]] = {
      placement = details.virt_text_pos,
      text = table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
      end, chunks)),
    }
  end
  return rows
end

describe('utils.lsp_codelens', function()
  local original, bufnr, clients, toggles

  before_each(function()
    original = {
      get_client = vim.lsp.get_client_by_id,
      get_clients = vim.lsp.get_clients,
      enable = vim.lsp.codelens.enable,
      range = vim.range.lsp,
      extmark = api.nvim_buf_set_extmark,
    }
    bufnr = api.nvim_create_buf(false, true)
    clients, toggles = {}, {}
    vim.lsp.get_client_by_id = function(id)
      return clients[id]
    end
    vim.lsp.get_clients = function(filter)
      return filter.bufnr == bufnr and clients or {}
    end
    vim.lsp.codelens.enable = function(enabled, filter)
      assert.equals(bufnr, filter.bufnr)
      toggles[#toggles + 1] = enabled
    end
  end)

  after_each(function()
    vim.lsp.get_client_by_id = original.get_client
    vim.lsp.get_clients = original.get_clients
    vim.lsp.codelens.enable = original.enable
    vim.range.lsp = original.range
    api.nvim_buf_set_extmark = original.extmark
    if api.nvim_buf_is_valid(bufnr) then
      codelens.detach_all(bufnr)
      api.nvim_buf_delete(bufnr, { force = true })
    end
  end)

  local function add_client(request, encoding, resolve)
    local id = #clients + 1
    clients[id] = {
      id = id,
      offset_encoding = encoding or 'utf-16',
      supports_method = function(_, method)
        return method == Methods.textDocument_codeLens
          or (resolve and method == Methods.codeLens_resolve)
      end,
      request = request,
    }
  end

  local function attach()
    codelens.set_context(bufnr, 'diffview', 'eol')
  end

  local function wait_for_rows(expected)
    assert.is_true(
      vim.wait(1000, function()
        return vim.deep_equal(expected, rendered_rows(bufnr))
      end, 10),
      vim.inspect({ expected = expected, actual = rendered_rows(bufnr) })
    )
  end

  local function drain_schedule()
    local drained = false
    vim.schedule(function()
      drained = true
    end)
    assert.is_true(
      vim.wait(1000, function()
        return drained
      end, 10),
      'expected scheduled render work to drain'
    )
  end

  local function queue_requests()
    local replies = {}
    add_client(function(_, method, _, reply)
      assert.equals(Methods.textDocument_codeLens, method)
      replies[#replies + 1] = reply
    end)
    return replies
  end

  local function event(name)
    api.nvim_exec_autocmds(name, { buffer = bufnr })
  end

  it(
    'renders joined rows sorted by byte column and title across clients, and filters the cache',
    function()
      api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'a😀bc', 'return value' })
      local start = lens(0, 0, 'Start')
      local zebra = lens(0, 3, '  Zebra  ')
      local alpha = lens(0, 5, 'Alpha')
      local run = lens(1, 0, 'Run Test')
      add_client(function(_, _, _, reply)
        reply(nil, { zebra, start })
      end)
      add_client(function(_, _, _, reply)
        reply(nil, { run, alpha })
      end, 'utf-8')

      attach()

      wait_for_rows({ [0] = eol('Start | Alpha | Zebra'), [1] = eol('Run Test') })
      local expected = {
        { client_id = 1, lens = start },
        { client_id = 1, lens = zebra },
        { client_id = 2, lens = alpha },
        { client_id = 2, lens = run },
      }
      assert.is_true(codelens.is_active(bufnr))
      assert.same(expected, codelens.get({ bufnr = bufnr }))
      assert.same({ expected[3], expected[4] }, codelens.get({ bufnr = bufnr, client_id = 2 }))
      assert.same({ false }, toggles)
    end
  )

  it('stacks contexts and restores native codelens only after the last owner clears', function()
    local replies = queue_requests()
    attach()
    replies[1](nil, { lens(0, 0, 'Lens Title') })
    local expected = { [0] = eol('Lens Title') }
    wait_for_rows(expected)

    codelens.set_context(bufnr, 'gitsigns_blame', 'eol')
    assert.same(expected, rendered_rows(bufnr))
    codelens.clear_context(bufnr, 'diffview')
    assert.same(expected, rendered_rows(bufnr))

    codelens.clear_context(bufnr, 'gitsigns_blame')
    assert.same({}, rendered_rows(bufnr))
    assert.equals(1, #replies)
    assert.same({ false, true }, toggles)
  end)

  it('clears for both insert events, refreshes on exit and rejects the old response', function()
    local replies = queue_requests()
    attach()
    replies[1](nil, { lens(0, 0, 'Initial Lens') })
    wait_for_rows({ [0] = eol('Initial Lens') })

    event('BufWritePost')
    event('InsertEnter')
    assert.same({}, rendered_rows(bufnr))
    event('InsertLeave')
    replies[3](nil, { lens(0, 0, 'Fresh Lens') })
    local fresh = { [0] = eol('Fresh Lens') }
    wait_for_rows(fresh)

    replies[2](nil, { lens(0, 0, 'Stale Lens') })
    drain_schedule()
    assert.same(fresh, rendered_rows(bufnr))

    event('TextChangedI')
    assert.same({}, rendered_rows(bufnr))
    assert.is_false(
      vim.wait(300, function()
        return #replies > 3
      end, 10),
      'insert edits must leave rows clear without refreshing'
    )
  end)

  it(
    'rejects a changedtick mismatch and debounces normal edits until insert cancels the timer',
    function()
      local replies = queue_requests()
      attach()
      api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'changed' })
      replies[1](nil, { lens(0, 0, 'Stale Lens') })
      drain_schedule()
      assert.same({}, rendered_rows(bufnr))
      assert.same({}, codelens.get({ bufnr = bufnr }))

      event('TextChanged')
      event('TextChanged')
      assert.equals(1, #replies)
      assert.is_true(
        vim.wait(1000, function()
          return #replies > 1
        end, 10),
        'expected debounced code lenses'
      )
      replies[2](nil, { lens(0, 0, 'After Edit') })
      wait_for_rows({ [0] = eol('After Edit') })

      event('TextChanged')
      assert.same({}, rendered_rows(bufnr))
      event('InsertEnter')
      assert.is_false(
        vim.wait(300, function()
          return #replies > 2
        end, 10),
        'expected a single refresh and cancellation on insert'
      )
    end
  )

  it('renders progressive resolves and coalesces callbacks in the same tick', function()
    local unresolved = { lens(0, 0, nil, 'a'), lens(0, 1, nil, 'b'), lens(0, 2, nil, 'c') }
    local replies, writes = {}, 0
    api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'function demo() end' })
    add_client(function(_, method, params, reply)
      if method == Methods.textDocument_codeLens then
        reply(nil, unresolved)
      else
        assert.equals(Methods.codeLens_resolve, method)
        assert.same(unresolved[params.range.start.character + 1], params)
        replies[params.data.id] = reply
      end
    end, nil, true)
    api.nvim_buf_set_extmark = function(buf, ns, ...)
      if buf == bufnr and ns == namespace then
        writes = writes + 1
      end
      return original.extmark(buf, ns, ...)
    end

    attach()
    drain_schedule()
    assert.same({}, rendered_rows(bufnr))
    replies.a(nil, lens(0, 0, 'Lens A'))
    wait_for_rows({ [0] = eol('Lens A') })
    replies.b(nil, lens(0, 1, 'Lens B'))
    replies.c(nil, lens(0, 2, 'Lens C'))
    wait_for_rows({ [0] = eol('Lens A | Lens B | Lens C') })
    assert.equals(2, writes)
  end)

  it(
    'skips invalid rows and blank titles, and falls back to the raw column on conversion failure',
    function()
      api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'a😀b' })
      local precise = lens(0, 3, 'After Emoji')
      local fallback = lens(0, 3, 'Fallback')
      vim.range.lsp = function(buf, range, encoding)
        if range == fallback.range then
          error('conversion unavailable')
        end
        return original.range(buf, range, encoding)
      end
      add_client(function(_, _, _, reply)
        reply(nil, { lens(5, 0, 'Out of Range'), lens(0, 0, '  '), precise, fallback })
      end)

      attach()

      wait_for_rows({ [0] = eol('Fallback | After Emoji') })
    end
  )

  it('cleans extmarks, cache and autocmds on final clear and ignores late replies', function()
    local replies = queue_requests()
    attach()
    replies[1](nil, { lens(0, 0, 'Detached Lens') })
    wait_for_rows({ [0] = eol('Detached Lens') })
    codelens.refresh(bufnr)

    codelens.clear_context(bufnr, 'diffview')
    replies[2](nil, { lens(0, 0, 'Late Lens') })
    drain_schedule()

    assert.same({}, rendered_rows(bufnr))
    assert.is_false(codelens.is_active(bufnr))
    assert.same({}, codelens.get({ bufnr = bufnr }))
    assert.same({}, api.nvim_get_autocmds({ group = augroup, buffer = bufnr }))
    assert.same({ false, true }, toggles)
  end)

  it('cancels a queued refresh on wipe and ignores a reply after the buffer is gone', function()
    local replies = queue_requests()
    attach()
    codelens.schedule_refresh(bufnr)
    api.nvim_buf_delete(bufnr, { force = true })
    replies[1](nil, { lens(0, 0, 'Late Lens') })

    assert.is_false(
      vim.wait(300, function()
        return #replies > 1
      end, 10),
      'a wiped buffer must not send another request'
    )
    assert.is_false(codelens.is_active(bufnr))
    assert.same({}, codelens.get({ bufnr = bufnr }))
    assert.same({ false }, toggles)
  end)
end)
