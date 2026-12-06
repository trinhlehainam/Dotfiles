local query = vim.treesitter.query.parse(
  'lua',
  [[
  (variable_declaration (assignment_statement (variable_list name: (identifier) @binding)))
  (variable_declaration (variable_list name: (identifier) @binding))
  (function_declaration name: (identifier) @function)
  (parameters name: (identifier) @parameter)
  (comment) @annotation
]]
)

local files = vim.system({ 'git', 'ls-files', '-z', '--', '*.lua' }):wait()
assert(files.code == 0, files.stderr)
local issues = {}
for _, path in ipairs(vim.split(files.stdout, '\0', { plain = true, trimempty = true })) do
  local source = table.concat(vim.fn.readfile(path), '\n')
  local root = vim.treesitter.get_string_parser(source, 'lua'):parse()[1]:root()
  for id, node in query:iter_captures(root, source) do
    local kind = query.captures[id]
    local name = vim.treesitter.get_node_text(node, source)
    local valid
    if kind == 'annotation' then
      local type_name = name:match('^%-%-%-@class%s+(.+)') or name:match('^%-%-%-@alias%s+(.+)')
      if type_name then
        type_name = type_name:gsub('^%b()%s*', ''):match('^[%w_.]+')
        name = type_name and type_name:match('[^.]+$') or ''
        valid = name:match('^%u[%w]*$')
      else
        valid = true
      end
    else
      valid = name:match('^_*[a-z][a-z0-9_]*$') or name == '_'
      if kind == 'binding' then
        -- Locals can also hold constants or class/enum objects supplied by plugins.
        valid = valid or name:match('^[A-Z][A-Z0-9_]*$') or name:match('^%u[%w]*$')
      end
    end
    if not valid then
      local row = node:range()
      table.insert(issues, ('%s:%d: %s %s'):format(path, row + 1, kind, name))
    end
  end
end
assert(#issues == 0, table.concat(issues, '\n'))
