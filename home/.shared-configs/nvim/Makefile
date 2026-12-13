.PHONY: test test-tmux test-ci test-tool-install test-plugin-load

test:
	nvim --headless --noplugin -u tests/plenary/minimal_init.lua -c "PlenaryBustedDirectory tests/plenary/spec/ { minimal_init = 'tests/plenary/minimal_init.lua', sequential = true }"

test-tmux:
	nvim --headless --noplugin -u tests/plenary/minimal_init.lua -c "lua require('plenary.busted').run('tests/plenary/integration/tmux_markers_spec.lua')"

test-ci:
	sh tests/run-ci.sh

# Opt-in: real downloads and compilation, with disposable XDG directories.
test-tool-install:
	python3 tests/run-tool-install.py

test-plugin-load:
	@set -eu; \
	: "$${NVIM_TEST_DATA_DIR:?set NVIM_TEST_DATA_DIR to the complete disposable Neovim data directory}"; \
	: "$${NVIM_TEST_LOCKFILE:?set NVIM_TEST_LOCKFILE to its matching lazy-lock.json}"; \
	stage=$$(mktemp -d); \
	trap 'rm -rf "$$stage"' 0; \
	unset NVIM_APPNAME NVIM VIM VIMRUNTIME; \
	export XDG_CONFIG_HOME="$$stage/config" XDG_DATA_HOME="$$stage/data"; \
	export XDG_STATE_HOME="$$stage/state" XDG_CACHE_HOME="$$stage/cache"; \
	export NVIM_TEST_STAGE="$$stage" NVIM_LOG_FILE="$$stage/launcher.log" TMPDIR="$$stage"; \
	mkdir -p "$$XDG_DATA_HOME"; \
	cp -RP "$$NVIM_TEST_DATA_DIR/." "$$XDG_DATA_HOME/nvim"; \
	cp "$$NVIM_TEST_LOCKFILE" "$$stage/lazy-lock.json"; \
	"$$(command -v nvim)" --headless --noplugin -u NONE -i NONE -l tests/plenary/integration/plugin_load.lua
