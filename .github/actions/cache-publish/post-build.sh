#!/bin/sh
set -eu
set -f
directory=${0%/*}
export XDG_CONFIG_HOME="$directory" HOME="$directory"
IFS= read -r cache < "$directory/cache-name"
# Nix provides a space-separated list of store paths. Store names cannot contain spaces.
# shellcheck disable=SC2086
set -- ${OUT_PATHS:?Nix did not supply its completed output paths}
exec "$directory/client/bin/attic" push "ci:$cache" "$@"
