local obsidian = require('utils.obsidian')
local image = require('plugins.img-clip').opts.default
local markdown = require('configs.lsp.markdown').servers.markdown_oxide

describe('Obsidian vault discovery', function()
  local root, buf, marker

  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
    vim.api.nvim_buf_delete(buf, { force = true })
    if marker then
      vim.uv.fs_unlink(marker)
      marker = nil
    end
    vim.fn.delete(root, 'rf')
  end)

  local function link(path, target)
    assert(vim.uv.fs_symlink(target, path, { dir = true, junction = vim.fn.has('win32') == 1 }))
    marker = path
  end

  local function check(note_dir, vault)
    vim.api.nvim_buf_set_name(buf, note_dir .. '/note.md')
    assert.equals(vault, obsidian.vault_root(buf))
    assert.equals(vault and 'Files' or 'assets', image.dir_path())
    local actual_root
    markdown.root_dir(buf, function(dir)
      actual_root = dir
    end)
    assert.equals(vault or note_dir, actual_root)
  end

  it('prefers the nearest vault, including a linked marker', function()
    vim.fn.mkdir(root .. '/outer/.obsidian', 'p')
    vim.fn.mkdir(root .. '/outer/notes', 'p')
    vim.fn.mkdir(root .. '/outer/inner/notes', 'p')
    vim.fn.mkdir(root .. '/marker-target', 'p')
    link(root .. '/outer/inner/.obsidian', root .. '/marker-target')

    check(root .. '/outer/notes', root .. '/outer')
    check(root .. '/outer/inner/notes', root .. '/outer/inner')
  end)

  it('ignores a dangling marker and uses the non-vault defaults', function()
    local notes = root .. '/notes'
    vim.fn.mkdir(notes, 'p')
    link(notes .. '/.obsidian', root .. '/missing')

    check(notes, nil)
  end)
end)

describe('Obsidian link completion', function()
  local buf, other, original_buf, searches, cancelled, source, original_now, now

  before_each(function()
    original_buf = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.b.obsidian_buffer = true
    searches, cancelled = {}, 0
    now, original_now = 0, vim.uv.now
    vim.uv.now = function()
      return now
    end
    source = {
      get_completions = function(_, context, callback)
        searches[#searches + 1] = context.line
        callback({ items = { { label = context.line } } })
        return function()
          cancelled = cancelled + 1
        end
      end,
    }
  end)

  after_each(function()
    vim.uv.now = original_now
    vim.api.nvim_set_current_buf(original_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
    if other then
      vim.api.nvim_buf_delete(other, { force = true })
      other = nil
    end
  end)

  -- Let the timer notice the current text, then move the clock.
  local function pass(ms)
    vim.wait(150)
    now = now + ms
    vim.wait(150)
  end

  -- Put the cursor on the last character, where Normal mode allows it.
  local function type_text(text, after)
    vim.api.nvim_set_current_line(text .. (after or ' '))
    vim.api.nvim_win_set_cursor(0, { 1, #text })
    return {
      id = 1,
      bufnr = vim.api.nvim_get_current_buf(),
      line = text .. ' ',
      cursor = { 1, #text },
    }
  end

  local function request(context)
    local result = { count = 0 }
    result.cancel = obsidian.complete_after_pause(source, context, function(response)
      result.count = result.count + 1
      result.response = response
    end)
    return result
  end

  it('searches once, for the text present when typing pauses', function()
    local first = request(type_text('[[bu'))
    pass(250)
    -- Auto-pairs closes the link after blink has made its request.
    local context = type_text('[[会議', ']]')
    pass(250)
    assert.equals(0, first.count)
    pass(100)
    assert.equals(1, first.count)
    assert.is_nil(first.response)
    assert.same({}, searches)

    -- Typing has already paused, so the request for the final text needs no second wait.
    local last = request(context)
    assert.same({ '[[会議 ' }, searches)
    assert.equals('[[会議 ', last.response.items[1].label)

    -- The menu keeps the last suggestions while the same link grows.
    local longer = request(type_text('[[会議a'))
    type_text('[[会議ab')
    pass(350)
    assert.equals(1, #searches)
    assert.equals(last.response, longer.response)
  end)

  it('keeps a settled prefix and suggestions within one buffer and link', function()
    request(type_text('[[budget'))
    pass(350)
    request(type_text('[[budgets'))
    type_text('[[budgets for')
    pass(350)
    assert.equals(1, #searches)

    other = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(other)
    vim.b.obsidian_buffer = true
    local first = request(type_text('[[budgets for'))
    assert.equals(0, first.count)
    local context = type_text('[[budgets for June')
    pass(350)
    assert.equals(1, first.count)
    assert.is_nil(first.response)

    context.id = 2
    local second = request(context)
    assert.equals(0, second.count)
    pass(350)
    assert.equals(1, second.count)
    assert.same({ '[[budget ', '[[budgets for June ' }, searches)
  end)

  it('cancels a waiting or running search', function()
    local waiting = request(type_text('[[budget'))
    waiting.cancel()
    pass(350)
    assert.same({}, searches)
    assert.equals(0, waiting.count)

    local running = request(type_text('[[budget'))
    pass(350)
    assert.equals(1, running.count)
    running.cancel()
    assert.equals(1, cancelled)
  end)

  it('answers at once outside links and outside vaults', function()
    for _, text in ipairs({ 'budget', '#budget', '[[budget]] and', '[[' }) do
      local result = request(type_text(text))
      assert.equals(1, result.count, text)
    end
    vim.b.obsidian_buffer = nil
    assert.equals(1, request(type_text('[[budget')).count)
  end)
end)
