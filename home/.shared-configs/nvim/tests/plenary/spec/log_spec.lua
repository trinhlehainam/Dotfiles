describe('config notifications', function()
  it('hold startup messages until Noice can show them', function()
    local notify, list_uis = vim.notify, vim.api.nvim_list_uis
    local shown = {}
    local function drain()
      vim.wait(20, function()
        return false
      end, 1)
    end
    vim.notify = function(message, _, opts)
      shown[#shown + 1] = { message, opts.title }
    end
    vim.api.nvim_list_uis = function()
      return { {} }
    end
    vim.g.lazy_did_setup, vim.g.did_very_lazy = true, nil

    require('utils.log').warn('unsupported key', 'project-settings')
    drain()
    local early = vim.deepcopy(shown)
    vim.api.nvim_exec_autocmds('User', { pattern = 'VeryLazy' })
    drain()

    vim.notify, vim.api.nvim_list_uis = notify, list_uis
    vim.g.lazy_did_setup = nil
    assert.same({}, early)
    assert.same({ { 'unsupported key', 'project-settings' } }, shown)
  end)
end)
