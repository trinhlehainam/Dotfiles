local wezterm = require('wezterm') ---@type Wezterm

local platform = require('utils.platform')
local strings = require('utils.strings')

local M = {}

---@type WslDomain[]|nil
local cached_domains = nil

---@type string|nil
local preferred = nil

---@type table<string, string>
local cached_windows_paths = {}

---@param wsl_distro string
---@param linux_path string
---@return string
local function windows_path_cache_key(wsl_distro, linux_path)
  return string.format('%s\0%s', wsl_distro, linux_path)
end

---@param domain_name string
---@return string|nil
function M.distro_from_domain_name(domain_name)
  local distro = domain_name:match('^WSL:(.+)$')
  if not distro then
    return nil
  end

  distro = strings.trim(distro)
  if distro == '' then
    return nil
  end

  return distro
end

---@param pane Pane
---@return string|nil
function M.pane_domain_name(pane)
  local ok, domain_name = pcall(function()
    return pane:get_domain_name()
  end)

  if not ok or type(domain_name) ~= 'string' or domain_name == '' then
    return nil
  end

  return domain_name
end

---@param pane Pane
---@return string|nil
function M.pane_distro(pane)
  local domain_name = M.pane_domain_name(pane)
  if not domain_name then
    return nil
  end

  return M.distro_from_domain_name(domain_name)
end

---@param wsl_distro string
---@param args string[]
---@return boolean,string|nil
local function run_wsl_command(wsl_distro, args)
  local command = {
    'wsl.exe',
    '-d',
    wsl_distro,
    '--',
  }

  for _, arg in ipairs(args) do
    table.insert(command, arg)
  end

  local ok, success, stdout, _ = pcall(wezterm.run_child_process, command)
  if not ok or not success then
    return false, nil
  end

  return true, stdout
end

---@param wsl_distro string
---@param linux_dir string
---@return boolean
function M.ensure_dir(wsl_distro, linux_dir)
  local success = run_wsl_command(wsl_distro, {
    'mkdir',
    '-p',
    linux_dir,
  })

  return success
end

---@param wsl_distro string
---@param linux_path string
---@return string|nil
function M.path_to_windows(wsl_distro, linux_path)
  local success, stdout = run_wsl_command(wsl_distro, {
    'wslpath',
    '-w',
    linux_path,
  })

  if not success or not stdout then
    return nil
  end

  local windows_path = strings.trim(stdout)
  if windows_path == '' then
    return nil
  end

  return windows_path
end

---@param wsl_distro string
---@param linux_path string
---@return string|nil
function M.path_to_windows_cached(wsl_distro, linux_path)
  local key = windows_path_cache_key(wsl_distro, linux_path)
  local cached = cached_windows_paths[key]
  if cached then
    return cached
  end

  local windows_path = M.path_to_windows(wsl_distro, linux_path)
  if not windows_path then
    return nil
  end

  cached_windows_paths[key] = windows_path
  return windows_path
end

---Set the preferred WSL distro name.
---
---Accepts either:
--- - a distro name like `Ubuntu`
--- - or a domain name like `WSL:Ubuntu`
---
---Set to nil/empty string to disable preference.
---@param value? string
function M.set_preferred(value)
  if value == nil or value == '' then
    preferred = nil
    return
  end

  preferred = value:gsub('^WSL:', '')
end

---@param wsl_domains WslDomain[]
---@return string|nil
local function find_default_wsl_domain(wsl_domains)
  if preferred then
    for _, domain in ipairs(wsl_domains) do
      local distro = M.distro_from_domain_name(domain.name) or domain.name
      if distro == preferred then
        return domain.name
      end
    end
  end

  if #wsl_domains > 0 then
    return wsl_domains[1].name
  end

  return nil
end

---Build the same list as `wezterm.default_wsl_domains()` from `wsl.exe -l -v`.
---Ref: https://github.com/wezterm/wezterm/blob/main/config/src/wsl.rs
---@param stdout string
---@return WslDomain[] domains empty when the output is not a distro list
local function parse_domains(stdout)
  local domains = {}
  local ok, listing = pcall(wezterm.utf16_to_utf8, stdout)
  if ok and listing:find('^%s*NAME%s') then
    for name in listing:gmatch('\n[* ] (%S+)') do
      table.insert(domains, { name = 'WSL:' .. name, distribution = name, default_cwd = '~' })
    end
  end
  return domains
end

local REFRESH_EXPIRY_SECONDS = 300

---Check for added or removed distros without blocking the GUI, and reload the
---config when the list changed. Failures keep the last good list.
local function refresh_domains()
  local state = wezterm.GLOBAL
  local started = os.time()
  -- Reloads share one `wsl.exe` until it exits or has hung for long enough.
  if state.wsl_refresh and started - state.wsl_refresh < REFRESH_EXPIRY_SECONDS then
    return
  end

  state.wsl_refresh = started
  local ok, success, stdout = pcall(wezterm.run_child_process, { 'wsl.exe', '-l', '-v' })
  if state.wsl_refresh ~= started then
    return -- expired; a newer check has taken over
  end
  state.wsl_refresh = nil

  local domains = ok and success and parse_domains(stdout) or {}
  if #domains == 0 then
    return
  end

  local current = cached_domains or {}
  local changed = #domains ~= #current
  for i, domain in ipairs(domains) do
    changed = changed or domain.name ~= current[i].name
  end
  if changed then
    state.wsl_domains = wezterm.json_encode(domains)
    wezterm.reload_configuration()
  end
end

---`wezterm.default_wsl_domains()` waits for `wsl.exe`, so its result is kept in
---`wezterm.GLOBAL` across reloads. Restarting WezTerm clears it.
---@return WslDomain[]
function M.domains()
  if not platform.is_win then
    return {}
  end

  if cached_domains then
    return cached_domains
  end

  local saved = wezterm.GLOBAL.wsl_domains
  if saved then
    cached_domains = wezterm.json_parse(saved)
  else
    cached_domains = wezterm.default_wsl_domains()
    -- An empty list may be a failed `wsl.exe`; ask again on the next load.
    if #cached_domains > 0 then
      wezterm.GLOBAL.wsl_domains = wezterm.json_encode(cached_domains)
    end
  end

  wezterm.time.call_after(1, refresh_domains)
  return cached_domains
end

---@return string|nil
function M.default_domain_name()
  if not platform.is_win then
    return nil
  end

  return find_default_wsl_domain(M.domains())
end

---@return string|nil
function M.default_distro()
  local name = M.default_domain_name()
  if not name then
    return nil
  end

  return M.distro_from_domain_name(name) or name
end

return M
