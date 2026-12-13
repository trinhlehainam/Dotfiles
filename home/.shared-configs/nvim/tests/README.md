# Neovim checks

From `home/.shared-configs/nvim` in a full repository checkout, run `make test-ci` for the Neovim specs and both terminal integrations. It needs a POSIX shell, Neovim 0.12 or later, Git, GNU Make, Bash, tmux and network access to stage the pinned plugins in a temporary directory. CI targets Neovim 0.12.7 and 0.13.0. Your interactive Neovim uses its own `lazy-lock.json`. [Test plugin revisions](plugins.lock)

With existing plugin checkouts, run these targets from the Neovim directory.

- `make test-nvim` runs the Neovim specs, including smart-splits, in a full checkout or a standalone copy of the Neovim subtree.
- `make test` runs the Neovim specs and WezTerm routing in a full checkout.
- `make test-wezterm` loads the pane and navigation modules under `home/dot_config/wezterm/utils` with a stubbed WezTerm API.
- `make test-tmux` uses Bash, tmux, `home/dot_bashrc` and `home/dot_tmux.conf` to test reattachment and marker cleanup.

Set a plugin's path when it lives outside the usual lazy.nvim directory, for example `PLENARY_DIR`, `MASON_DIR` or `MASON_DAP_DIR`. Use `SPEC` with `make test` or `make test-nvim` to run one file. Pass `NVIM` on the Make command line to select a Neovim executable for the Plenary checks.

```sh
make test SPEC=tests/plenary/spec/project_detection_spec.lua NVIM=/path/to/nvim
```

For real Mason downloads and a parser build, run `make test-tool-install` with Python, Node/npm, a C compiler and the Tree-sitter CLI installed. Set `NVIM_TEST_PLUGIN_DIR` if your local plugin checkouts live outside the standard lazy.nvim data directory.

Before and after plugin upgrades, run `make test-plugin-load` with a complete disposable Neovim data directory and its matching `lazy-lock.json`. The data directory is the application directory containing `lazy/`, `site/` and any provisioned tools.

```sh
NVIM_TEST_DATA_DIR=/scratch/data/nvim \
  NVIM_TEST_LOCKFILE=/scratch/config/nvim/lazy-lock.json make test-plugin-load
```

The check copies the data and lock to a temporary directory. It redirects absolute links into the copy and rejects broken links or links outside the supplied data directory. It starts the full config in a fixture vault, loads the remaining enabled plugins and reports revisions, load coverage, skipped conditions and warnings.

Source and setup errors and error-level notifications fail the check. It collects callbacks for one second after loading, then reports results before shutdown. Exit handlers and later callbacks are outside this check. Run `make test-ci` separately for the pinned suite.

## Compatibility pins

- `barbar.nvim` is pinned to `337ecfadb8bf005050990bf2f624dc4fc828dabd` for its guard around `BufModifiedSet`. Return to a version range once a release tag includes the guard. On 0.13 the spec defers redraws from `OptionSet` for `modified` so a hidden edit keeps the visible buffer highlighted. Running `:BarbarDisable` and then `:BarbarEnable` resets this workaround until the next Neovim start. Remove the delay once upstream handles hidden edits correctly. [Pinned event handling](https://github.com/romgrk/barbar.nvim/blob/337ecfadb8bf005050990bf2f624dc4fc828dabd/lua/barbar/events.lua#L196-L213)
- `markdown-table-wrap.nvim` is pinned to `d24b66b80ba43f93c1fbc80e9408acc71dc05fcc`. On 0.13 the plugin spec registers `OptionSet` for `modified` and keeps `BufWritePost` as a separate handler. Remove the compatibility hooks after pinning an upstream fix and verifying both Reader activation paths. [Upstream issue](https://github.com/ice345/markdown-table-wrap.nvim/issues/11)

Update the plugin spec and its entry in `tests/plugins.lock` together. Run `make test-ci` and `make test-plugin-load` on both builds. [Updating an existing install](../doc/language-tooling.md)
