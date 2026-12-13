# Neovim checks

From `home/.shared-configs/nvim` in a full repository checkout, run `make test-ci` in a POSIX shell with Neovim 0.12+, Git, Make, Bash, tmux and network access. It fetches the test plugins into a temporary directory. Your interactive Neovim uses its own `lazy-lock.json`. [Test plugin revisions](plugins.lock)

To use existing plugin checkouts, run `make test` for the Neovim specs and `make test-tmux` for the terminal integration. Set a plugin’s path when it lives outside the usual lazy.nvim directory, for example `PLENARY_DIR`, `MASON_DIR` or `MASON_DAP_DIR`.

To run one spec, pass its path to Plenary.

```sh
nvim --headless --noplugin -u tests/plenary/minimal_init.lua \
  -c "lua require('plenary.busted').run('tests/plenary/spec/project_detection_spec.lua')"
```

For real Mason downloads and a parser build, run `make test-tool-install` with Python, Node/npm, a C compiler and the Tree-sitter CLI installed. Set `NVIM_TEST_PLUGIN_DIR` if your local plugin checkouts live outside the standard lazy.nvim data directory.

Before and after plugin upgrades, run `make test-plugin-load` with a complete disposable Neovim data directory and its matching `lazy-lock.json`. The data directory is the application directory containing `lazy/`, `site/` and any provisioned tools.

```sh
NVIM_TEST_DATA_DIR=/scratch/data/nvim \
  NVIM_TEST_LOCKFILE=/scratch/config/nvim/lazy-lock.json make test-plugin-load
```

The check copies the data and lock to a temporary directory. It redirects absolute links into the copy and rejects broken links or links outside the supplied data directory. It starts the full config in a fixture vault, loads the remaining enabled plugins and reports revisions, load coverage, skipped conditions and warnings.

Source and setup errors and error-level notifications fail the check. It collects callbacks for one second after loading, then reports results before shutdown. Exit handlers and later callbacks are outside this check. Run `make test-ci` separately for the pinned suite.
