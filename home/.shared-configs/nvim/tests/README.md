# Neovim checks

From `home/.shared-configs/nvim` in a full repository checkout, run `make test-ci` for the Neovim specs and both terminal integrations. It needs a POSIX shell, Neovim 0.12 or later, Git, GNU Make, Bash and tmux. Staging uncached plugins also needs network access. CI targets Neovim 0.12.7 and 0.13.0. Your interactive Neovim uses its own `lazy-lock.json`. [Test plugin revisions](plugins.lock)

For repeated runs, set `NVIM_TEST_PLUGIN_CACHE` to a dedicated local directory you trust.
The first run saves a bare Git repository for each pinned commit. Later runs can work
offline while all pins are cached. Every run still checks out fresh files in a temporary
directory. An absent or unusable entry falls back to GitHub. Delete stale or broken
entries to reclaim space or repopulate them. Leave the variable unset for a fresh fetch.

```sh
NVIM_TEST_PLUGIN_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/nvim-test-plugins" make test-ci
```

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

Before and after upgrading Neovim or its plugins, run `make test-plugin-load` with the build under test first on `PATH`. Supply a complete disposable Neovim data directory and its matching `lazy-lock.json`. The data directory is the application directory containing `lazy/`, `site/` and any provisioned tools.

```sh
NVIM_TEST_DATA_DIR=/scratch/data/nvim \
  NVIM_TEST_LOCKFILE=/scratch/config/nvim/lazy-lock.json make test-plugin-load
```

The check copies the data and lock to a temporary directory. It redirects absolute links into the copy and rejects broken links or links outside the supplied data directory. It starts the full config in a fixture vault, checks that the plugin revisions match the lock, loads the remaining enabled plugins and reports load coverage, skipped conditions and warnings.

Source and setup errors and error-level notifications fail the check. It collects callbacks for one second after loading, then reports results before shutdown. Shutdown, later callbacks, interactive UI, normal lazy-load triggers, VS Code and filetype- or project-specific actions need separate checks. Run `make test-ci` separately for the pinned suite.

## Short feedback during development

While editing, use `make test-nvim SPEC=tests/plenary/spec/project_detection_spec.lua` with the relevant spec and installed plugins. For a full check, `make test-ci-summary` runs the same pinned suite as `make test-ci`. It prints the log path before starting, then a pass summary or up to 30 lines from the first failing spec. For setup failures it shows the end of the log. The complete log stays in `TMPDIR` (default `/tmp`) so you can inspect warnings or share the result without rerunning the suite.

For a change that needs both Neovim versions, run them one at a time on a memory-constrained host. Run startup benchmarks separately from the suite and other CPU-heavy tasks.

## Compatibility pins

- `laravel.nvim` is pinned to `a50d0e9e846841a8c24dc517a66286031ec5ac90`, the revision that `features/laravel_reuse.lua` was tested with. That file keeps the view list and override signs between buffer switches. If a newer revision differs, the plugin's own code runs instead and only the saving is lost. Remove the file and the pin once upstream shares its views loader and keeps the signs of an unchanged class.
- `barbar.nvim` is pinned to `337ecfadb8bf005050990bf2f624dc4fc828dabd` for its guard around `BufModifiedSet`. Return to a version range once a release tag includes the guard. On 0.13 the spec defers redraws from `OptionSet` for `modified` so a hidden edit keeps the visible buffer highlighted. Running `:BarbarDisable` and then `:BarbarEnable` resets this workaround until the next Neovim start. Remove the delay once upstream handles hidden edits correctly. [Pinned event handling](https://github.com/romgrk/barbar.nvim/blob/337ecfadb8bf005050990bf2f624dc4fc828dabd/lua/barbar/events.lua#L196-L213)

Update the plugin spec's `commit` and its entry in `tests/plugins.lock` together. Run `make test-ci` and `make test-plugin-load` on both builds. [Updating an existing install](../doc/language-tooling.md)
