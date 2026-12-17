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
