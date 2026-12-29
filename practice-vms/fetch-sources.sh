#!/usr/bin/env bash
# Usage: fetch-sources.sh <sources-file> <destination>
# Clones each app at its pinned commit and removes the published solutions.
set -euo pipefail
list=$1 dest=$2
while read -r name url commit; do
  [[ -z $name || $name == \#* ]] && continue
  if [[ ! -d $dest/$name ]]; then
    # Work in a temporary folder, so a failed run can be repeated and never
    # leaves a copy that still holds the solutions.
    tmp=$dest/.$name.partial
    rm -rf "${tmp:?}"
    git clone -q "$url" "$tmp"
    git -C "$tmp" checkout -q "$commit"
    rm -rf "${tmp:?}"/{.git,solutions,.exploit,exploit,documentation-dvcsharp-book}
    mv "$tmp" "$dest/$name"
  fi
done <"$list"
