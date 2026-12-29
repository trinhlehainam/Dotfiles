local wezterm = require('wezterm') ---@type Wezterm
local tabline = wezterm.plugin.require('https://github.com/michaelbrusegard/tabline.wez')

tabline.setup({
  options = {
    icons_enabled = true,
    theme = 'Kanagawa (Gogh)',
    tabs_enabled = true,
    theme_overrides = {},
    section_separators = {
      left = wezterm.nerdfonts.pl_left_hard_divider,
      right = wezterm.nerdfonts.pl_right_hard_divider,
    },
    component_separators = {
      left = wezterm.nerdfonts.pl_left_soft_divider,
      right = wezterm.nerdfonts.pl_right_soft_divider,
    },
    tab_separators = {
      left = wezterm.nerdfonts.pl_left_hard_divider,
      right = wezterm.nerdfonts.pl_right_hard_divider,
    },
  },
  sections = {
    tabline_a = { 'mode' },
    tabline_b = { 'workspace' },
    -- Use format items for literal text. tabline treats a plain string as a component name and
    -- searches the disk for that module on every render, because Lua does not cache a failed require.
    tabline_c = { { Text = ' ' } },
    tab_active = {
      'index',
      { 'parent', padding = 0 },
      { Text = '/' },
      { 'cwd', padding = { left = 0, right = 1 } },
      { 'zoomed', padding = 0 },
    },
    tab_inactive = { 'index', { 'process', padding = { left = 0, right = 1 } } },
    -- Windows metrics spawn PowerShell and load its profile on every update.
    tabline_x = wezterm.target_triple:find('windows') and {}
      or { { 'ram', use_pwsh = true }, { 'cpu', use_pwsh = true } },
    tabline_y = { 'datetime', 'battery' },
    tabline_z = { 'domain' },
  },
  extensions = {},
})

--- @type ConfigModule
return {
  apply_to_config = tabline.apply_to_config,
}
