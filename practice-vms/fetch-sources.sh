#!/usr/bin/env bash
# Usage: fetch-sources.sh <sources-file> <destination>
# Clones each app at its pinned commit and removes the published solutions.
set -euo pipefail
list=$1 dest=$2
while read -r name url commit; do
  [[ -z $name || $name == \#* ]] && continue
  if [[ ! -d $dest/$name ]]; then
    git clone -q "$url" "$dest/$name"
    git -C "$dest/$name" checkout -q "$commit"
    rm -rf "${dest:?}/${name:?}"/{.git,solutions,.exploit,exploit,documentation-dvcsharp-book}
  fi
done <"$list"
