.PHONY: test test-nvim test-wezterm test-tmux test-ci test-ci-summary test-tool-install test-plugin-load

# A terminal inside Neovim inherits the parent RPC address in $NVIM.
NVIM = nvim
unexport NVIM
SPEC =
# Keep paths literal when exporting Make overrides.
override SPEC := $(value SPEC)
export SPEC
# Native Windows Make can launch the executable without a POSIX shell.
ifneq ($(filter %mingw32,$(MAKE_HOST)),)
PYTHON ?= python
plenary_nvim = "$(value NVIM)"
else
PYTHON ?= python3
export PLENARY_NVIM := $(value NVIM)
plenary_nvim = "$$PLENARY_NVIM"
endif
plenary = $(plenary_nvim) --headless --noplugin -u tests/plenary/minimal_init.lua -c "DotfilesTest $(1)" -c "cquit 1"
wezterm_test = tests/plenary/integration/wezterm_navigation_spec.lua \
	dot_config/wezterm/utils/pane.lua dot_config/wezterm/utils/navigation.lua

test: test-nvim
ifeq ($(SPEC),)
test: test-wezterm
endif

test-nvim:
	$(call plenary)

test-wezterm:
	$(call plenary,$(wezterm_test))
	$(call plenary,tests/plenary/integration/wezterm_executable_spec.lua dot_config/wezterm/utils/executable.lua)

test-tmux:
	$(call plenary,tests/plenary/integration/tmux_markers_spec.lua dot_tmux.conf dot_bashrc)
	$(call plenary,tests/plenary/integration/tmux_startup_spec.lua dot_tmux.conf dot_bash_aliases dot_zsh_aliases)

test-ci:
	sh tests/run-ci.sh

test-ci-summary:
	@sh tests/run-ci-summary.sh

# Opt-in: real downloads and compilation, with disposable XDG directories.
test-tool-install:
	"$(value PYTHON)" tests/run-tool-install.py

.PHONY: test-template-parsers
test-template-parsers:
	"$(value PYTHON)" tests/run-tool-install.py template_parsers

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
	nvim=$$(command -v nvim); \
	data_name=$$("$$nvim" --headless --noplugin -u NONE -i NONE \
		-c 'lua io.write(vim.fs.basename(vim.fn.stdpath("data")))' -c 'qa!'); \
	case "$$data_name" in \
		nvim|nvim-data) ;; \
		*) echo "Unexpected Neovim data directory name: '$$data_name'" >&2; exit 1 ;; \
	esac; \
	mkdir -p "$$XDG_DATA_HOME"; \
	cp -RP "$$NVIM_TEST_DATA_DIR/." "$$XDG_DATA_HOME/$$data_name"; \
	cp "$$NVIM_TEST_LOCKFILE" "$$stage/lazy-lock.json"; \
	"$$nvim" --headless --noplugin -u NONE -i NONE -l tests/plenary/integration/plugin_load.lua
