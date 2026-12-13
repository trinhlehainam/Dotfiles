local config = require('configs.lsp.php').servers.intelephense
local server = require('intelephense_server')
local command = 'IntelephenseIndexWorkspace'

describe('configs.lsp.php index command', function()
  local buffers, sessions

  local function make_buffer(root)
    local bufnr = vim.api.nvim_create_buf(false, false)
    vim.api.nvim_buf_set_name(bufnr, vim.fs.joinpath(root, 'source.php'))
    vim.bo[bufnr].filetype = 'php'
    buffers[#buffers + 1] = bufnr
    return bufnr
  end

  local function start_client(root, bufnr, base)
    local client_config =
      vim.tbl_extend('force', base or vim.lsp.config.intelephense, { root_dir = root })
    local id = assert(vim.lsp.start(client_config, {
      bufnr = bufnr,
      attach = bufnr ~= nil,
      reuse_client = function()
        return false
      end,
    }))
    local client = assert(vim.lsp.get_client_by_id(id))
    assert.is_true(vim.wait(1000, function()
      return client.initialized
    end))
    return client
  end

  after_each(function()
    assert.is_true(vim.wait(1000, function()
      local pending = false
      for _, client in ipairs(vim.lsp.get_clients()) do
        if client.name == 'intelephense' or client.name == 'other-test-server' then
          client:stop(true)
          pending = true
        end
      end
      return not pending and vim.fn.exists(':' .. command) == 0
    end))
    for _, bufnr in ipairs(buffers) do
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
  end)

  local function configure(init_options)
    local transport
    transport, sessions = server({})
    buffers = {}
    vim.lsp.config.intelephense = vim.tbl_extend('force', config, {
      cmd = transport,
      init_options = init_options,
    })
  end

  for _, bang in ipairs({ false, true }) do
    it(
      'gracefully restarts the current workspace ' .. (bang and 'with a bang' or 'without a bang'),
      function()
        local inherited = { clearCache = not bang, storagePath = 'old-cache', preserve = true }
        configure(vim.deepcopy(inherited))
        local root, other_root = vim.fn.tempname(), vim.fn.tempname()
        local bufnr = make_buffer(root)
        local original = start_client(root, bufnr)
        local other = start_client(other_root, make_buffer(other_root))
        vim.api.nvim_set_current_buf(bufnr)

        local stop, force_arg = original.stop
        function original:stop(force)
          force_arg = force
          return stop(self, force)
        end

        vim.cmd(command .. (bang and '!' or ''))

        assert.is_true(
          vim.wait(1000, function()
            local clients = vim.lsp.get_clients({ bufnr = bufnr, name = 'intelephense' })
            return sessions[1].stopped and #clients == 1 and clients[1].id ~= original.id
          end),
          'expected shutdown, exit and restart'
        )
        assert.is_false(force_arg)
        assert.is_true(sessions[1].shutdown)
        assert.is_nil(sessions[1].forced)
        assert.is_false(other:is_stopped())
        assert.equals(root, sessions[3].root)
        assert.same({
          clearCache = bang,
          storagePath = vim.fn.stdpath('cache') .. '/intelephense',
          preserve = true,
        }, sessions[3].init_options)
        assert.same(inherited, vim.lsp.config.intelephense.init_options)
      end
    )
  end

  it('leaves both clients running when only a different server is attached here', function()
    configure()
    local root, other_root = vim.fn.tempname(), vim.fn.tempname()
    local php = start_client(root, make_buffer(root))
    local bufnr = make_buffer(other_root)
    local other = start_client(other_root, bufnr, { name = 'other-test-server', cmd = server({}) })
    vim.api.nvim_set_current_buf(bufnr)

    vim.cmd(command)

    assert.is_false(php:is_stopped())
    assert.is_false(other:is_stopped())
    assert.equals(1, #sessions)
  end)

  it('keeps the command through replacement and removes it after the last exit', function()
    configure()
    assert.equals(0, vim.fn.exists(':' .. command))
    local root = vim.fn.tempname()
    local bufnr = make_buffer(root)
    local original = start_client(root, bufnr)
    local replacement = start_client(root)
    assert.equals(2, vim.fn.exists(':' .. command))

    original:stop(true)
    local before_attach, reattached, cleanup_ran
    vim.schedule(function()
      before_attach = vim.fn.exists(':' .. command)
      reattached = vim.lsp.buf_attach_client(bufnr, replacement.id)
      vim.schedule(function()
        cleanup_ran = true
      end)
    end)
    assert.is_true(
      vim.wait(1000, function()
        return cleanup_ran and vim.lsp.get_client_by_id(original.id) == nil
      end),
      'expected the old client to exit and deferred command cleanup to run'
    )
    assert.equals(2, before_attach)
    assert.is_true(reattached)
    assert.equals(2, vim.fn.exists(':' .. command))

    replacement:stop(true)
    assert.is_true(
      vim.wait(1000, function()
        return vim.fn.exists(':' .. command) == 0
      end),
      'expected the command to disappear after the last exit'
    )
  end)
end)
