# Neovim checks

From this Neovim directory, run `make test-ci` with Neovim 0.12+, Git, Make, Bash, tmux and network access. It fetches the [test plugin revisions](plugins.lock) into a temporary directory. For existing plugin checkouts use `make test` and `make test-tmux`.

To run one spec, pass its path to Plenary.

```sh
nvim --headless --noplugin -u tests/plenary/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/plenary/spec/project_detection_spec.lua')"
```

For real Mason downloads and a parser build, run `make test-tool-install` with Python, Node/npm, a C compiler and the Tree-sitter CLI installed. Set `NVIM_TEST_PLUGIN_DIR` if your local plugin checkouts live outside the standard lazy.nvim data directory.
