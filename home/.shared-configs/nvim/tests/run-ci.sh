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
  INDENT_BLANKLINE_DIR MASON_DIR MASON_DAP_DIR SMART_SPLITS_DIR SMART_SPLITS_TMUX_DIR SMART_SPLITS_WEZTERM_DIR

cache=${NVIM_TEST_PLUGIN_CACHE:-}
if [ -n "$cache" ]; then
  mkdir -p "$cache" "$XDG_DATA_HOME/nvim/lazy"
  cache=$(CDPATH='' cd "$cache" && pwd -P)
fi

cr=$(printf '\r')
while read -r repo revision || [ -n "$repo" ]; do
  revision=${revision%"$cr"}
  case "$revision" in
    ''|*[!0-9a-f]*) echo "Invalid revision for $repo" >&2; exit 1 ;;
  esac
  [ "${#revision}" -eq 40 ] || { echo "Expected a full commit ID for $repo" >&2; exit 1; }
  dir="$XDG_DATA_HOME/nvim/lazy/${repo##*/}"
  [ ! -e "$dir" ] || { echo "Duplicate plugin directory for $repo" >&2; exit 1; }
  # Only reuse Git objects. Each run gets private files at the locked commit.
  if [ -n "$cache" ] && [ -d "$cache/$revision.git" ]; then
    if git clone -q --no-hardlinks --no-checkout "$cache/$revision.git" "$stage/restore" &&
       git -C "$stage/restore" checkout -q --detach "$revision"; then
      mv "$stage/restore" "$dir"
      continue
    fi
    echo "Ignoring unusable cache entry for $repo" >&2
    rm -rf "$stage/restore"
  fi
  git init -q "$dir"
  git -C "$dir" fetch -q --depth=1 "https://github.com/$repo.git" "$revision"
  git -C "$dir" checkout -q --detach "$revision"
  if [ -n "$cache" ] && [ ! -e "$cache/$revision.git" ] && seed=$(mktemp -d "$cache/.seed.XXXXXXXX"); then
    # Publish a complete entry on the same filesystem. Concurrent writers may race.
    git clone -q --bare --no-hardlinks "$dir" "$seed/$revision.git" &&
      mv "$seed/$revision.git" "$cache/" ||
      echo "Could not cache $repo, continuing with the fresh checkout" >&2
    rm -rf "$seed"
  fi
done < tests/plugins.lock

make test-nvim SPEC=
make test-wezterm
make test-tmux
