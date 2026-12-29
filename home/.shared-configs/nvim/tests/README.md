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
- `make test-wezterm` loads the pane, navigation and executable lookup modules under `home/dot_config/wezterm/utils` with a stubbed WezTerm API.
- `make test-tmux` uses Bash, tmux, `home/dot_bashrc`, `home/dot_bash_aliases` and `home/dot_tmux.conf` to test reattachment, marker cleanup and plugin startup order.

Set a plugin's path when it lives outside the usual lazy.nvim directory, for example `PLENARY_DIR`, `MASON_DIR`, `CRATES_DIR` or `DIFFVIEW_DIR`. Use `SPEC` with `make test` or `make test-nvim` to run one file. Pass `NVIM` on the Make command line to select a Neovim executable for the Plenary checks.

```sh
make test SPEC=tests/plenary/spec/project_detection_spec.lua NVIM=/path/to/nvim
```

For staging changes, run all five suites. They use the real Diffview-plus writer in disposable Git repositories and compare the raw bytes in the index.

```sh
make test-nvim SPEC=tests/plenary/spec/diffview_write_spec.lua
make test-nvim SPEC=tests/plenary/spec/diffview_history_spec.lua
make test-nvim SPEC=tests/plenary/spec/diffview_source_spec.lua
make test-nvim SPEC=tests/plenary/spec/diffview_mixed_spec.lua
make test-nvim SPEC=tests/plenary/spec/diffview_order_spec.lua
```

- `diffview_write_spec.lua` covers BOM restoration, [explicit CP932 selection](../doc/project-settings.md#staging-with-diffview), literal filenames, file modes and line endings under `core.autocrlf=input` and `true`.
- `diffview_history_spec.lua` covers undo and redo across writes, short and disabled undo histories, complete transfers and changes to Git conversion rules.
- `diffview_source_spec.lua` covers which pane supplied each pending line after moves, duplicates, filters, corrected slips and comparison switches.
- `diffview_mixed_spec.lua` covers UTF-8 and CP932 comparisons, including partial conversions, changes to the working file and undo after staging a deletion.
- `diffview_order_spec.lua` covers identical lines from different panes, the nearest source for a paste, which pane supplied the latest text after numeric and unique sorts, Git encoding rules that change before a write, and recovery after an ambiguous sort.
- `git_diffview_codelens_spec.lua` covers display, merge conflicts and buffer selection. It uses a directory junction on Windows and a directory symlink on macOS and Linux.

The full runner starts each spec in its own process. The staging suites make many Git calls. On native Windows each staging suite has a six-minute limit and the hook suite has 90 seconds. The default limit is 50 seconds per file.

After updating Snacks, run `make test-nvim SPEC=tests/plenary/spec/snacks_notifier_spec.lua`. It checks the rendered height for wide characters and blank lines, the screen column after a tab across a wrap, and the original text in notification history. Set `SNACKS_DIR` for a nonstandard checkout.

Also run `make test-nvim SPEC=tests/plenary/spec/git_branches_preview_spec.lua`. The branch picker relies on Snacks building its Git command synchronously. The test compares the newest 200 commits with the full preview and checks that other pickers keep their original command.

The Cargo activation spec opens new and existing manifests with lazy.nvim and crates.nvim. The Go launch spec runs through nvim-dap to a test adapter. For a live check, open a Go project, set a breakpoint and start a Delve configuration with `"mode": "auto"`. In a trusted Vue project with a distinct local TypeScript version, verify diagnostics at startup and again after selecting the workspace SDK with `:TypeScriptVersion`.

Two opt-in checks download tools or build parsers in temporary directories. Both need Python 3, a C compiler and the Tree-sitter CLI. Select a different Python executable with `make test-template-parsers PYTHON=/path/to/python`. Set `NVIM_TEST_PLUGIN_DIR` if your plugin checkouts live outside the standard lazy.nvim data directory.

- `make test-tool-install` also needs Node/npm. It installs Pyright, Ruff and the Python parser and checks that the first buffer attaches and reuses its clients. On Windows without Make, run `python tests/run-tool-install.py` with the desired `nvim.exe` on `PATH`.
- `make test-template-parsers` opens Blade and Razor files and checks the first buffer for host, HTML, PHP, JavaScript and CSS highlights. Run it after updating Neovim or nvim-treesitter. The local [Razor injection query](../queries/razor/injections.scm) keeps nested HTML ranges in order. Remove it when this check passes with the upstream query on both supported builds.

Before and after upgrading Neovim or its plugins, run `make test-plugin-load` with the build under test first on `PATH`. Supply a complete disposable Neovim data directory and its matching `lazy-lock.json`. The data directory is the application directory containing `lazy/`, `site/` and any provisioned tools.

```sh
NVIM_TEST_DATA_DIR=/scratch/data/nvim \
  NVIM_TEST_LOCKFILE=/scratch/config/nvim/lazy-lock.json make test-plugin-load
```

The check copies the data and lock to a temporary directory. It redirects absolute links into the copy and rejects broken links or links outside the supplied data directory. It starts the full config in a fixture vault and checks each plugin revision against the lock, running up to four Git processes at once. It then loads the remaining enabled plugins and reports coverage, skipped conditions and warnings. The child gets 60 seconds on native Windows to allow for Git process startup and 30 seconds elsewhere.

Source and setup errors and error-level notifications fail the check. It collects callbacks for one second after loading, then reports results before shutdown. Shutdown, later callbacks, interactive UI, normal lazy-load triggers, VS Code and filetype- or project-specific actions need separate checks. Run `make test-ci` separately for the pinned suite.

## Short feedback during development

While editing, use `make test-nvim SPEC=tests/plenary/spec/project_detection_spec.lua` with the relevant spec and installed plugins. For a full check, `make test-ci-summary` runs the same pinned suite as `make test-ci`. It prints the log path before starting, then a pass summary or up to 30 lines from the first failing spec. For setup failures it shows the end of the log. The complete log stays in `TMPDIR` (default `/tmp`) so you can inspect warnings or share the result without rerunning the suite.

For a change that needs both Neovim versions, run them one at a time on a memory-constrained host. Run startup benchmarks separately from the suite and other CPU-heavy tasks.

## Compatibility pins

- `laravel.nvim` is pinned to `a50d0e9e846841a8c24dc517a66286031ec5ac90`. It builds a fresh views loader for each completion or diagnostic request. [The provider](../lua/plugins/laravel.lua) skips only that loader's watcher to avoid rerunning PHP for obsolete requests. Before upgrading, run `make test-nvim SPEC=tests/plenary/spec/laravel_views_spec.lua` and verify that creating, renaming and deleting a Blade file updates completion and diagnostics. Remove the override and pin when upstream manages its own watcher lifetime.

- `barbar.nvim` is pinned to `337ecfadb8bf005050990bf2f624dc4fc828dabd` for its guard around `BufModifiedSet`. Return to a version range once a release tag includes the guard. On 0.13 the spec defers redraws from `OptionSet` for `modified` so a hidden edit keeps the visible buffer highlighted. Running `:BarbarDisable` and then `:BarbarEnable` resets this workaround until the next Neovim start. Remove the delay once upstream handles hidden edits correctly. [Pinned event handling](https://github.com/romgrk/barbar.nvim/blob/337ecfadb8bf005050990bf2f624dc4fc828dabd/lua/barbar/events.lua#L196-L213)

- Mason 2.3.1 can report a missing link target on Windows when the [staging directory move](https://github.com/mason-org/mason.nvim/blob/v2.3.1/lua/mason-core/installer/context/init.lua) fails and the [filesystem helper](https://github.com/mason-org/mason.nvim/blob/v2.3.1/lua/mason-core/fs.lua) discards the error. The [Windows workaround](../lua/utils/mason_windows.lua) retries the move before linking. After a Mason upgrade, run `make test-nvim SPEC=tests/plenary/spec/mason_install_spec.lua` and the native installation check. Remove the workaround when Mason handles transient locks itself.

The test lock also records [Diffview-plus 0.40](https://github.com/dlyongemallo/diffview-plus.nvim/tree/8ff0bced00ec2b1f054f062e35aa83934d941693) and [crates.nvim on main](https://github.com/saecki/crates.nvim/tree/c5c50753e2b067b0a78eb96e6b3abccd960f7b8d). Recheck the Git adapter's temporary-file write and the first manifest attachment when updating these plugins.

For hard pins, update the plugin spec's `commit` and its entry in `tests/plugins.lock` together. Run `make test-ci` and `make test-plugin-load` on both builds. [Updating an existing install](../doc/language-tooling.md#updating-an-existing-install)
