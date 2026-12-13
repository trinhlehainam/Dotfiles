local h = require('project_settings_harness')

h.setup()

local conform = require('conform')
local project = require('configs.project')
local tooling = require('configs.project.tooling')

describe('project formatter inheritance', function()
  local root

  before_each(function()
    h.reset_to_scratch()
    root = h.mktemp_root(h.new_base(), 'formatter-inheritance')
  end)

  after_each(function()
    tooling.invalidate()
    conform.formatters.project_custom = nil
  end)

  local cases = {
    {
      name = 'preserves formatter inherit=false',
      inherit = false,
      args = { '--base' },
      expected_args = { '--base', '--project' },
    },
    {
      name = 'preserves formatter inherit=stylua',
      inherit = 'stylua',
      args = { '--base' },
      expected_args = { '--base', '--project' },
    },
    {
      name = 'appends arguments to a custom formatter with implicit inheritance',
      args = { '--base' },
      expected_args = { '--base', '--project' },
    },
    {
      name = 'appends arguments to an argless custom formatter with implicit inheritance',
      expected_args = { '--project' },
    },
  }

  it('keeps user append_args when a project extends an inherited formatter', function()
    conform.formatters.project_custom = {
      inherit = 'stylua',
      args = { '--base' },
      append_args = function()
        return { '--global' }
      end,
    }
    h.write_json(h.join(root, '.nvim', 'tooling.json'), {
      formatters = { project_custom = { args_append = { '--project' } } },
    })
    local buf = h.edit(h.join(root, 'sample.lua'))
    assert.same({}, project.get_project_formatters(buf))
    local config = assert(conform.get_formatter_config('project_custom', buf))
    assert.same({ '--base', '--global', '--project' }, config.args(config, { bufnr = buf }))
  end)

  it('skips unknown project linters and preserves later changes to a definition', function()
    local original_lint = package.loaded.lint
    local base_linter = { cmd = 'known' }
    local lint = { linters = { known = base_linter } }
    package.loaded.lint = lint
    local ok, err = xpcall(function()
      h.write_json(h.join(root, '.nvim', 'tooling.json'), {
        filetypes = { lua = { linters = { 'missing', 'known' } } },
        linters = { known = { args_append = { '--local' } } },
      })
      local buf = h.edit(h.join(root, 'sample.lua'))
      assert.same({ 'known' }, project.get_project_linters(buf))
      assert.same({ '--local' }, lint.linters.known().args)
      local replacement = { cmd = 'updated' }
      lint.linters.known = replacement
      tooling.invalidate()
      assert.equals(replacement, lint.linters.known)
    end, debug.traceback)
    package.loaded.lint = original_lint
    assert(ok, err)
  end)

  for _, case in ipairs(cases) do
    it(case.name, function()
      conform.formatters.project_custom = {
        command = 'customfmt',
        args = case.args,
        inherit = case.inherit,
      }
      h.write_json(h.join(root, '.nvim', 'tooling.json'), {
        filetypes = { lua = { formatters = { 'project_custom' } } },
        formatters = { project_custom = { args_append = { '--project' } } },
      })
      local file = h.join(root, 'sample.lua')
      h.write_file(file, '')
      local bufnr = h.edit(file)
      assert.same({ 'project_custom' }, project.get_project_formatters(bufnr))

      local config, err = conform.get_formatter_config('project_custom', bufnr)

      assert.is_nil(err)
      assert.is_table(config)
      assert.equals('customfmt', config.command)
      if case.inherit ~= nil then
        assert.equals(case.inherit, conform.formatters.project_custom(bufnr).inherit)
      end
      local args = config.args
      if type(args) == 'function' then
        args = args(config, { bufnr = bufnr })
      end
      assert.same(case.expected_args, args)
    end)
  end
end)

describe('project tooling overrides', function()
  local root, settings, stub_conform, stub_lint, original_conform, original_lint

  local function base_formatter()
    return { command = 'stubfmt', args = { '--base' } }
  end

  local function base_linter()
    return { cmd = 'stublint', args = { '--base' } }
  end

  before_each(function()
    h.reset_to_scratch()
    root = h.mktemp_root(h.new_base(), 'tooling-overrides')
    settings = h.join(root, '.nvim', 'tooling.json')
    original_conform, original_lint = package.loaded.conform, package.loaded.lint
    stub_conform = { formatters = { stubfmt = base_formatter } }
    stub_lint = { linters = { stublint = base_linter } }
    package.loaded.conform, package.loaded.lint = stub_conform, stub_lint
  end)

  after_each(function()
    tooling.invalidate()
    package.loaded.conform, package.loaded.lint = original_conform, original_lint
  end)

  local function write_tooling(overrides)
    h.write_json(
      settings,
      vim.tbl_extend('force', {
        filetypes = { php = { formatters = { 'stubfmt' }, linters = { 'stublint' } } },
      }, overrides)
    )
  end

  local function open_project_file()
    local file = h.join(root, 'sample.php')
    h.write_file(file, '<?php\n')
    local buf = h.edit(file)
    h.wait_for_filetype(buf, 'php', 'tooling should resolve for PHP')
    return buf
  end

  local function get_tools(buf)
    assert.same({ 'stubfmt' }, project.get_project_formatters(buf))
    assert.same({ 'stublint' }, project.get_project_linters(buf))
  end

  it('restores tooling bases on reload before reinstalling overrides', function()
    local function write_append(arg)
      write_tooling({
        formatters = { stubfmt = { args_append = { arg } } },
        linters = { stublint = { args_append = { arg } } },
      })
    end

    local function assert_append(buf, arg)
      local formatter = stub_conform.formatters.stubfmt(buf)
      assert.same({ arg }, formatter.append_args)
      assert.same({ '--base', arg }, formatter.args(formatter, { bufnr = buf }))
      assert.same({ '--base', arg }, stub_lint.linters.stublint().args)
    end

    write_append('--project-1')
    local buf = open_project_file()
    get_tools(buf)
    assert_append(buf, '--project-1')

    local other = h.edit(h.join(h.new_base(), 'other.php'))
    assert.same({ '--base' }, stub_conform.formatters.stubfmt(other).args)
    assert.same({ '--base' }, stub_lint.linters.stublint().args)
    vim.api.nvim_set_current_buf(buf)

    write_append('--project-2')
    h.reload()
    assert.equals(base_formatter, stub_conform.formatters.stubfmt)
    assert.equals(base_linter, stub_lint.linters.stublint)
    get_tools(buf)
    assert_append(buf, '--project-2')

    write_tooling({})
    h.reload()
    get_tools(buf)
    assert.equals(base_formatter, stub_conform.formatters.stubfmt)
    assert.equals(base_linter, stub_lint.linters.stublint)
  end)

  it('rejects incomplete formatter and linter argv overrides from tooling settings', function()
    vim.cmd('messages clear')
    write_tooling({
      formatters = {
        stubfmt = {
          args = { '--project-1', '', 42, true, '--project-2' },
          args_append = { flag = '--not-a-list' },
        },
      },
      linters = { stublint = { args_append = { '--append-1', '', 42, false, '--append-2' } } },
    })
    local buf = open_project_file()
    get_tools(buf)
    assert.same({ '--base' }, stub_conform.formatters.stubfmt(buf).args)
    assert.same({ '--base' }, stub_lint.linters.stublint().args)

    local expected_warnings = {
      'formatters.stubfmt.args',
      'formatters.stubfmt.args_append',
      'linters.stublint.args_append',
    }
    local warned_keys
    assert.is_true(vim.wait(1000, function()
      warned_keys = {}
      local messages = vim.api.nvim_exec2('messages', { output = true }).output
      for key in messages:gmatch('Ignored unsupported key "([^"]+)" in %.nvim/tooling%.json') do
        table.insert(warned_keys, key)
      end
      return #warned_keys >= #expected_warnings
    end, 10))
    assert.same(expected_warnings, warned_keys)
  end)
end)
