describe('configs.spawn', function()
  local uv = vim.uv
  local original_spawn = uv.spawn
  local original_path = vim.env.PATH
  local root
  local started

  local function write(path, lines, mode)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(lines, path)
    assert(uv.fs_chmod(path, mode or 493)) -- 0755
  end

  local function script(dir, label)
    write(root .. '/' .. dir .. '/tool', { '#!/bin/sh', 'echo ' .. label })
  end

  local function path_of(...)
    return table.concat(
      vim.tbl_map(function(dir)
        return dir:sub(1, 1) == '=' and dir:sub(2) or root .. '/' .. dir
      end, { ... }),
      ':'
    )
  end

  local function run(name, opts)
    local ok, result = pcall(function()
      return vim.system({ name }, opts):wait(5000)
    end)
    if not ok then
      return { error = tostring(result):match('E%u+') }
    end
    return { code = result.code, out = vim.trim(result.stdout) }
  end

  -- libuv's own search is the reference for every case.
  local function same_as_libuv(name, opts)
    local wrapped = uv.spawn
    uv.spawn = original_spawn
    local expected = run(name, opts)
    uv.spawn = wrapped
    started = {}
    assert.same(expected, run(name, opts))
    return expected
  end

  before_each(function()
    if vim.fn.has('win32') == 1 then
      return
    end
    root = vim.fn.resolve(vim.fn.tempname())
    vim.fn.mkdir(root, 'p')
    started = {}
    uv.spawn = function(cmd, ...)
      started[#started + 1] = cmd
      return original_spawn(cmd, ...)
    end
    require('configs.spawn').setup()
  end)

  after_each(function()
    uv.spawn = original_spawn
    vim.env.PATH = original_path
    if root then
      vim.fn.delete(root, 'rf')
    end
  end)

  local function unix_it(name, test)
    it(name, function()
      if vim.fn.has('win32') == 0 then
        test()
      end
    end)
  end

  it('leaves native Windows alone', function()
    local original_has = vim.fn.has
    vim.fn.has = function(feature)
      return feature == 'win32' and 1 or original_has(feature)
    end
    local before = uv.spawn
    local ok, err = pcall(require('configs.spawn').setup)
    local after = uv.spawn
    vim.fn.has = original_has
    assert.is_true(ok, err)
    assert.equals(before, after)
  end)

  unix_it('starts the first match by full path in one attempt', function()
    script('b', 'first')
    script('c', 'second')
    vim.env.PATH = path_of('missing', 'b', 'c')
    assert.equals('first', same_as_libuv('tool').out)
    assert.same({ root .. '/b/tool' }, started)
  end)

  unix_it('skips directories, plain files and files used as directories', function()
    vim.fn.mkdir(root .. '/dir/tool', 'p')
    write(root .. '/plain/tool', { '#!/bin/sh', 'echo plain' }, 420) -- 0644
    write(root .. '/file', {})
    script('good', 'good')
    vim.env.PATH = path_of('dir', 'plain', 'file', 'good')
    assert.equals('good', same_as_libuv('tool').out)
    assert.same({ root .. '/good/tool' }, started)
  end)

  unix_it('continues past a script whose interpreter is missing', function()
    write(root .. '/broken/tool', { '#!' .. root .. '/no-interpreter' })
    script('good', 'good')
    vim.env.PATH = path_of('broken', 'good')
    assert.equals('good', same_as_libuv('tool').out)
    -- One attempt: a second one would lose the output, because the first opened the pipes.
    assert.same({ 'tool' }, started)
  end)

  unix_it('ignores clear_env without env, like luv', function()
    script('good', 'good')
    vim.env.PATH = path_of('good')
    assert.equals('good', same_as_libuv('tool', { clear_env = true }).out)
    local outputs = {}
    for _, spawn in ipairs({ original_spawn, uv.spawn }) do
      local pipe = assert(uv.new_pipe())
      local text = ''
      local handle =
        assert(spawn('tool', { clear_env = true, stdio = { nil, pipe } }, function() end))
      pipe:read_start(function(_, data)
        text = data and text .. data or text
        if not data then
          pipe:close()
          handle:close()
          outputs[#outputs + 1] = text
        end
      end)
      vim.wait(5000, function()
        return pipe:is_closing()
      end)
    end
    assert.same({ 'good\n', 'good\n' }, outputs)
  end)

  unix_it('continues past scripts whose interpreter cannot start', function()
    script('good', 'good')
    write(root .. '/directory/tool', { '#!' .. root })
    write(root .. '/plain', {}, 420)
    write(root .. '/not-executable/tool', { '#!' .. root .. '/plain' })
    write(root .. '/nested/tool', { '#!' .. root .. '/directory/tool' })
    -- The kernel takes the carriage return as part of the name.
    write(root .. '/crlf/tool', { '#!/bin/sh\r', 'echo crlf' })
    for _, dir in ipairs({ 'directory', 'not-executable', 'nested', 'crlf' }) do
      vim.env.PATH = path_of(dir, 'good')
      assert.equals('good', same_as_libuv('tool').out, dir)
      assert.same({ 'tool' }, started)
    end
  end)

  unix_it('starts a script through another script', function()
    write(root .. '/interpreter', { '#!/bin/sh', 'echo nested' })
    write(root .. '/nested/tool', { '#! ' .. root .. '/interpreter' })
    vim.env.PATH = path_of('nested')
    assert.equals('nested', same_as_libuv('tool').out)
    assert.same({ root .. '/nested/tool' }, started)
  end)

  unix_it('accepts an interpreter line without a final newline', function()
    write(root .. '/good/tool', {})
    local file = assert(io.open(root .. '/good/tool', 'wb'))
    file:write('#!/bin/sh')
    file:close()
    vim.env.PATH = path_of('good')
    assert.equals(0, same_as_libuv('tool').code)
    assert.same({ root .. '/good/tool' }, started)
  end)

  unix_it('continues past a binary whose loader is missing', function()
    if vim.fn.has('linux') == 0 then
      return
    end
    local source = assert(io.open(uv.fs_realpath(vim.fn.exepath('env')), 'rb'))
    local binary = source:read('*a')
    source:close()
    local broken, count = binary:gsub('(/ld%-)%w', '%1#', 1)
    if count == 0 then
      return -- Static binaries have no loader.
    end
    script('good', 'good')
    for dir, content in pairs({ intact = binary, broken = broken }) do
      write(root .. '/' .. dir .. '/tool', {})
      local file = assert(io.open(root .. '/' .. dir .. '/tool', 'wb'))
      file:write(content)
      file:close()
    end
    vim.env.PATH = path_of('broken', 'good')
    assert.equals('good', same_as_libuv('tool').out)
    assert.same({ 'tool' }, started)
    vim.env.PATH = path_of('intact', 'good')
    assert.equals(0, same_as_libuv('tool').code)
    assert.same({ root .. '/intact/tool' }, started)
  end)

  unix_it('leaves unknown formats and changes of user to libuv', function()
    write(root .. '/text/tool', { 'echo text' })
    script('good', 'good')
    vim.env.PATH = path_of('text', 'good')
    assert.equals('ENOEXEC', same_as_libuv('tool').error)
    assert.same({ 'tool' }, started)

    vim.env.PATH = path_of('good')
    for _, id in ipairs({ { uid = uv.getuid() }, { gid = uv.getgid() } }) do
      started = {}
      local done = false
      local handle = uv.spawn('tool', id, function()
        done = true
      end)
      assert.same({ 'tool' }, started)
      if handle then
        vim.wait(5000, function()
          return done
        end)
        handle:close()
      end
    end
  end)

  unix_it('installs only once', function()
    local before = uv.spawn
    require('configs.spawn').setup()
    assert.equals(before, uv.spawn)
  end)

  unix_it('searches the PATH given to the child', function()
    script('editor', 'editor')
    script('child', 'child')
    vim.env.PATH = path_of('editor')
    assert.equals('child', same_as_libuv('tool', { env = { PATH = path_of('child') } }).out)
    assert.same({ root .. '/child/tool' }, started)
    assert.equals('ENOENT', same_as_libuv('tool', { clear_env = true, env = { A = '1' } }).error)
  end)

  unix_it('leaves relative and empty entries to libuv, which resolves them in cwd', function()
    script('cwd/bin', 'relative')
    script('cwd', 'empty')
    script('good', 'good')
    local opts = { cwd = root .. '/cwd' }
    vim.env.PATH = path_of('=bin', 'good')
    assert.equals('relative', same_as_libuv('tool', opts).out)
    assert.same({ 'tool' }, started)
    vim.env.PATH = path_of('=', 'good')
    assert.equals('empty', same_as_libuv('tool', opts).out)
    vim.env.PATH = path_of('good', '=bin')
    assert.equals('good', same_as_libuv('tool', opts).out)
    assert.same({ root .. '/good/tool' }, started)
  end)

  unix_it('sees PATH changes and tools installed or removed during the session', function()
    script('late', 'late')
    vim.env.PATH = path_of('early')
    assert.equals('ENOENT', same_as_libuv('tool').error)
    vim.env.PATH = path_of('early', 'late')
    assert.equals('late', same_as_libuv('tool').out)
    script('early', 'early')
    assert.equals('early', same_as_libuv('tool').out)
    vim.fn.delete(root .. '/early', 'rf')
    assert.equals('late', same_as_libuv('tool').out)
  end)

  unix_it('reports the same errors as libuv', function()
    write(root .. '/plain/tool', {}, 420)
    assert(uv.fs_symlink('loop', root .. '/loop'))
    script('good', 'good')
    vim.env.PATH = path_of('plain')
    assert.equals('EACCES', same_as_libuv('tool').error)
    vim.env.PATH = path_of('loop', 'good')
    assert.equals('ELOOP', same_as_libuv('tool').error)
    vim.env.PATH = path_of('good')
    assert.equals('ENOENT', same_as_libuv('tool', { cwd = root .. '/no-cwd' }).error)
    assert.is_false(pcall(uv.spawn, 'tool'))
  end)

  unix_it('does not touch names with a slash', function()
    script('good', 'good')
    assert.equals('good', same_as_libuv('./tool', { cwd = root .. '/good' }).out)
    assert.same({ './tool' }, started)
  end)

  unix_it('works in a fast event and still reports the exit', function()
    script('good', 'good')
    vim.env.PATH = path_of('good')
    local code, spawn_error
    local timer = assert(uv.new_timer())
    timer:start(0, 0, function()
      timer:close()
      local ok, handle, pid = pcall(uv.spawn, 'tool', {}, function(exit_code)
        code = exit_code
      end)
      if not (ok and handle and type(pid) == 'number') then
        spawn_error = tostring(handle)
      end
    end)
    vim.wait(5000, function()
      return code ~= nil or spawn_error ~= nil
    end)
    assert.is_nil(spawn_error)
    assert.equals(0, code)
    assert.same({ root .. '/good/tool' }, started)
  end)
end)
