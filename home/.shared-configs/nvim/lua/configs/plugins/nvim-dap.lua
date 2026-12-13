local dap = require('dap')
local dapui = require('dapui')

-- Dap UI setup
-- For more information, see |:help nvim-dap-ui|
dapui.setup()

dap.listeners.after.event_initialized['dapui_config'] = dapui.open
dap.listeners.before.event_terminated['dapui_config'] = dapui.close
dap.listeners.before.event_exited['dapui_config'] = dapui.close

require('nvim-dap-virtual-text').setup({})

vim.api.nvim_set_hl(0, 'DapBreakpoint', { ctermbg = 0, fg = '#993939', bg = '#31353f' })
vim.api.nvim_set_hl(0, 'DapLogPoint', { ctermbg = 0, fg = '#61afef', bg = '#31353f' })
vim.api.nvim_set_hl(0, 'DapStopped', { ctermbg = 0, fg = '#98c379', bg = '#31353f' })

local signs = {
  { 'DapBreakpoint', '🔴', 'DapBreakpoint' },
  { 'DapBreakpointCondition', '🔴', 'DapBreakpoint' },
  { 'DapBreakpointRejected', '', 'DapBreakpoint' },
  { 'DapLogPoint', '', 'DapLogPoint' },
  { 'DapStopped', '', 'DapStopped' },
}
for _, sign in ipairs(signs) do
  local name, text, highlight = unpack(sign)
  vim.fn.sign_define(
    name,
    { text = text, texthl = highlight, linehl = highlight, numhl = highlight }
  )
end

local adapters = require('configs.lsp').dap
require('mason-nvim-dap').setup({
  automatic_installation = false,
})
require('features.dap_install').setup(adapters)
