#!/usr/bin/env bash
set -euo pipefail

candidate=$PWD
reference=$candidate/.ifrl-comparator-reference

if [[ ! $TRUSTED_SHA =~ ^[0-9a-f]{40}$ || $TRUSTED_SHA =~ ^0+$ ]] ||
  [[ $(git -C "$reference" rev-parse HEAD) != "$TRUSTED_SHA" ]]; then
  echo 'Comparator requires the checked-out GitHub event base commit.' >&2
  exit 2
fi
if [[ $NIX_SHELL != . && ! $NIX_SHELL =~ ^[.]#[a-zA-Z0-9._-]+$ ]]; then
  echo 'Comparator requires a local flake shell from the trusted base.' >&2
  exit 2
fi

challenge_dir=$(mktemp -d)
trap 'rm -rf -- "$challenge_dir"' EXIT
for file in comparator.json comparator-challenge.ndjson; do
  if ! git -C "$reference" show "$TRUSTED_SHA:.ci/$file" > "$challenge_dir/$file" ||
    [[ ! -s $challenge_dir/$file ]]; then
    echo "Comparator requires .ci/$file in the trusted base commit." >&2
    exit 2
  fi
done

cd "$reference"
# Arguments are expanded by the inner shell after entering the base's Nix shell.
# shellcheck disable=SC2016
nix develop "$NIX_SHELL" "${NIX_LOCK:---no-write-lock-file}" --command bash -euo pipefail -c '
  cd "$1"
  exec lake comparator --config "$2/comparator.json" \
    --challenge-from-export "$2/comparator-challenge.ndjson"
' bash "$candidate" "$challenge_dir"
