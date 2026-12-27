#!/bin/sh
set -eu

command -v tmux >/dev/null || { echo 'test-ci requires tmux for its integration test' >&2; exit 1; }
stage=$(mktemp -d)
trap 'rm -rf "$stage"' 0
export XDG_CONFIG_HOME="$stage/config" XDG_DATA_HOME="$stage/data"
export XDG_CACHE_HOME="$stage/cache" XDG_STATE_HOME="$stage/state"

unset CRATES_DIR DIFFVIEW_DIR SCOPE_DIR SNACKS_DIR
unset NVIM_APPNAME PLENARY_DIR CODESETTINGS_DIR CONFORM_DIR LAZY_DIR DAP_DIR NIO_DIR \
  AUTO_SESSION_DIR BLINK_CMP_DIR EASY_DOTNET_DIR LSPCONFIG_DIR RENDER_MARKDOWN_DIR \
  MASON_DIR MASON_DAP_DIR SMART_SPLITS_DIR SMART_SPLITS_TMUX_DIR SMART_SPLITS_WEZTERM_DIR

cr=$(printf '\r')
while read -r repo revision || [ -n "$repo" ]; do
  dir="$XDG_DATA_HOME/nvim/lazy/${repo##*/}"
  git init -q "$dir"
  git -C "$dir" fetch -q --depth=1 "https://github.com/$repo.git" "${revision%"$cr"}"
  git -C "$dir" checkout -q --detach FETCH_HEAD
done < tests/plugins.lock

make test-nvim SPEC=
make test-wezterm
make test-tmux
