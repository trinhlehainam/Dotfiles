#!/bin/sh
set -eu

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
export XDG_CONFIG_HOME="$stage/config" XDG_DATA_HOME="$stage/data"
export XDG_CACHE_HOME="$stage/cache" XDG_STATE_HOME="$stage/state"

while read -r repo revision; do
  dir="$XDG_DATA_HOME/nvim/lazy/${repo##*/}"
  git init -q "$dir"
  git -C "$dir" fetch -q --depth=1 "https://github.com/$repo.git" "$revision"
  git -C "$dir" checkout -q --detach FETCH_HEAD
done < tests/plugins.lock

make test test-tmux
