-- Formatter for format_on_save_spec.lua. Run with `nvim -l`, so that it works without a POSIX shell.
local mode, file, job = arg[1], arg[2], arg[3]

local function record(name, value)
  local handle = assert(io.open(job .. name, 'a'))
  handle:write(value, '\n')
  handle:close()
end

local function wait_for_release()
  while not vim.uv.fs_stat(job .. '.release') do
    vim.wait(10)
  end
end

local function format(text)
  return (text:gsub('raw', 'done'))
end

local function format_file()
  local handle = assert(io.open(file, 'r'))
  local text = handle:read('*a')
  handle:close()
  handle = assert(io.open(file, 'w'))
  handle:write(format(text))
  handle:close()
end

local function format_stdin()
  io.stdout:write(format(io.stdin:read('*a')))
end

local modes = {
  -- Edits a file in place, like PHP CS Fixer and Pint.
  gated_file = function()
    record('.runs', 'run')
    wait_for_release()
    format_file()
  end,
  -- Reads stdin and writes stdout, like CSharpier and blade-formatter.
  gated_stdin = function()
    record('.runs', 'run')
    wait_for_release()
    format_stdin()
  end,
  fast = function()
    record('.runs', 'run')
    format_stdin()
  end,
  -- Never settles, so a second write that formats again would repeat forever.
  growing = function()
    record('.runs', 'run')
    io.stdout:write(io.stdin:read('*a'), 'x\n')
  end,
  -- Exceeds the usual limit for formatting before the write.
  slow = function()
    vim.uv.sleep(700)
    format_stdin()
  end,
  failing = function()
    io.stderr:write('broken\n')
    os.exit(1)
  end,
  empty = function() end,
  -- Prints a complete line and then hangs, as a formatter killed halfway would.
  hanging = function()
    io.stdout:write('partial\n')
    io.stdout:flush()
    record('.runs', 'run')
    vim.wait(60000) -- Unlike uv.sleep(), this lets SIGTERM end the process.
  end,
  quick_file = function()
    vim.uv.sleep(100)
    format_file()
  end,
  hanging_file = function()
    record('.pids', vim.uv.os_getpid())
    vim.wait(60000) -- Unlike uv.sleep(), this lets SIGTERM end the process.
  end,
}
modes[mode]()
