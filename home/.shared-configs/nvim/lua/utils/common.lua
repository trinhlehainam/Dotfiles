local M = {}

local uname = vim.uv.os_uname()
M.IS_WINDOWS = uname.sysname:find('Windows') ~= nil

---@param base? string[]
---@param extra? string[]
---@return string[]
function M.merge_unique_strings(base, extra)
  local merged = vim.deepcopy(base or {})
  local seen = {}

  for _, value in ipairs(merged) do
    seen[value] = true
  end

  for _, value in ipairs(extra or {}) do
    if type(value) == 'string' and value ~= '' and not seen[value] then
      seen[value] = true
      table.insert(merged, value)
    end
  end

  return merged
end

---@param filetype string
---@return string[]
function M.filetype_keys(filetype)
  if type(filetype) ~= 'string' or filetype == '' then
    return {}
  end

  local keys = {}
  local seen = {}

  for _, part in ipairs(vim.split(filetype, '.', { plain = true })) do
    if part ~= '' and not seen[part] then
      seen[part] = true
      table.insert(keys, part)
    end
  end

  if not seen[filetype] then
    table.insert(keys, filetype)
  end

  return keys
end

---@param tbl table|nil
---@return string[]
function M.sorted_keys(tbl)
  local keys = vim.tbl_keys(tbl or {})
  table.sort(keys)
  return keys
end

return M
