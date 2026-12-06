# Neovim checks

From `home/.shared-configs/nvim` in a full repository checkout, run `make test-ci` in a POSIX shell with Neovim 0.12+, Git, Make, Bash, tmux and network access. It fetches the test plugins into a temporary directory. Your interactive Neovim uses its own `lazy-lock.json`. [Test plugin revisions](plugins.lock)

To use existing plugin checkouts, run `make test` for the Neovim specs and `make test-tmux` for the terminal integration. Set a plugin’s path when it lives outside the usual lazy.nvim directory, for example `PLENARY_DIR`, `MASON_DIR` or `MASON_DAP_DIR`.

To run one spec, pass its path to Plenary.

```sh
nvim --headless --noplugin -u tests/plenary/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/plenary/spec/project_detection_spec.lua')"
```

For real Mason downloads and a parser build, run `make test-tool-install` with Python, Node/npm, a C compiler and the Tree-sitter CLI installed. Set `NVIM_TEST_PLUGIN_DIR` if your local plugin checkouts live outside the standard lazy.nvim data directory.
